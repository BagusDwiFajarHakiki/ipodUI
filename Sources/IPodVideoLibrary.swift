import UIKit
import Darwin

final class IPodLocalHLSServer {
    static let shared = IPodLocalHLSServer()

    private let lock = NSLock()
    private var manifests: [String: Data] = [:]
    private var tokenOrder: [String] = []
    private var tokenByBodyHash: [String: String] = [:]
    private var listenFD: Int32 = -1
    private(set) var port: UInt16 = 0
    private let acceptQueue = DispatchQueue(label: "ipod.local.hls.accept", qos: .userInitiated)
    private let clientQueue = DispatchQueue(label: "ipod.local.hls.client", qos: .userInitiated, attributes: .concurrent)

    private init() {}

    func registerManifest(_ body: String) -> URL? {
        guard ensureRunning(), port > 0, let data = body.data(using: .utf8) else { return nil }
        let cacheKey = "\(body.count)_\(body.hashValue)"
        lock.lock()
        if let existingToken = tokenByBodyHash[cacheKey], manifests[existingToken] == data {
            let currentPort = port
            lock.unlock()
            return URL(string: "http://127.0.0.1:\(currentPort)/\(existingToken).m3u8")
        }
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        manifests[token] = data
        tokenOrder.append(token)
        tokenByBodyHash[cacheKey] = token
        while tokenOrder.count > 128 {
            let evicted = tokenOrder.removeFirst()
            manifests.removeValue(forKey: evicted)
        }
        let currentPort = port
        lock.unlock()
        return URL(string: "http://127.0.0.1:\(currentPort)/\(token).m3u8")
    }

    private func ensureRunning() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if listenFD >= 0 && port > 0 {
            return true
        }
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }

        var yes: Int32 = 1
        Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindOK: Int32 = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindOK == 0 else {
            Darwin.close(fd)
            return false
        }

        var boundAddr = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameOK: Int32 = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.getsockname(fd, sockPtr, &boundLen)
            }
        }
        guard nameOK == 0, Darwin.listen(fd, 16) == 0 else {
            Darwin.close(fd)
            return false
        }

        let assignedPort = UInt16(bigEndian: boundAddr.sin_port)
        guard assignedPort > 0 else {
            Darwin.close(fd)
            return false
        }
        self.listenFD = fd
        self.port = assignedPort
        self.tokenByBodyHash.removeAll()

        acceptQueue.async { [weak self] in
            self?.acceptLoop(listenFD: fd)
        }
        return true
    }

    private func acceptLoop(listenFD: Int32) {
        while true {
            var clientAddr = sockaddr()
            var clientLen = socklen_t(MemoryLayout<sockaddr>.size)
            let clientFD = Darwin.accept(listenFD, &clientAddr, &clientLen)
            if clientFD < 0 {
                if errno == EINTR { continue }
                break
            }
            var noSigPipe: Int32 = 1
            Darwin.setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
            clientQueue.async { [weak self] in
                self?.handleClient(clientFD: clientFD)
            }
        }
        lock.lock()
        if self.listenFD == listenFD {
            self.listenFD = -1
            self.port = 0
        }
        lock.unlock()
        Darwin.close(listenFD)
    }

    private func handleClient(clientFD: Int32) {
        defer { Darwin.close(clientFD) }
        var buffer = [UInt8](repeating: 0, count: 4096)
        let bytesRead = Darwin.recv(clientFD, &buffer, buffer.count, 0)
        guard bytesRead > 0 else { return }
        let reqText = String(bytes: buffer[0..<bytesRead], encoding: .utf8) ?? ""
        let firstLine = reqText.components(separatedBy: "\r\n").first ?? ""
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2 else { return }
        let method = String(parts[0]).uppercased()
        var path = String(parts[1])
        if let qIdx = path.firstIndex(of: "?") {
            path = String(path[..<qIdx])
        }
        let token = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .replacingOccurrences(of: ".m3u8", with: "")

        lock.lock()
        let body = manifests[token]
        lock.unlock()

        if let body = body {
            let header = "HTTP/1.1 200 OK\r\nContent-Type: application/vnd.apple.mpegurl\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
            if let headerData = header.data(using: .utf8) {
                sendAll(headerData, to: clientFD)
                if method != "HEAD" {
                    sendAll(body, to: clientFD)
                }
            }
        } else {
            let notFound = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            if let data = notFound.data(using: .utf8) {
                sendAll(data, to: clientFD)
            }
        }
    }

    private func sendAll(_ data: Data, to fd: Int32) {
        data.withUnsafeBytes { (rawBuf: UnsafeRawBufferPointer) in
            guard let base = rawBuf.baseAddress else { return }
            var totalSent = 0
            while totalSent < data.count {
                let n = Darwin.send(fd, base.advanced(by: totalSent), data.count - totalSent, 0)
                if n <= 0 {
                    if errno == EINTR { continue }
                    break
                }
                totalSent += n
            }
        }
    }
}

struct IPodVideoItem: Codable {
    let videoId: String
    let title: String
    let channelName: String
    let channelId: String?
    let duration: TimeInterval
    let thumbnailURL: String
    let publishedTimeText: String?

    init(
        videoId: String,
        title: String,
        channelName: String,
        channelId: String? = nil,
        duration: TimeInterval,
        thumbnailURL: String,
        publishedTimeText: String? = nil
    ) {
        self.videoId = videoId
        self.title = title
        self.channelName = channelName
        self.channelId = channelId
        self.duration = duration
        self.thumbnailURL = thumbnailURL
        self.publishedTimeText = publishedTimeText
    }
}

struct IPodVideoQualityOption: Equatable {
    let id: String
    let label: String
    let height: Int
    let maxSize: CGSize
    let peakBitRate: Double
    let directURL: URL?
    let userAgent: String?
    let hlsManifestBody: String?

    init(
        id: String,
        label: String,
        height: Int,
        maxSize: CGSize,
        peakBitRate: Double,
        directURL: URL?,
        userAgent: String?,
        hlsManifestBody: String? = nil
    ) {
        self.id = id
        self.label = label
        self.height = height
        self.maxSize = maxSize
        self.peakBitRate = peakBitRate
        self.directURL = directURL
        self.userAgent = userAgent
        self.hlsManifestBody = hlsManifestBody
    }

    func resolvedPlaybackURL() -> URL? {
        if let body = hlsManifestBody, !body.isEmpty,
           let localURL = IPodLocalHLSServer.shared.registerManifest(body) {
            return localURL
        }
        return directURL
    }

    static func == (lhs: IPodVideoQualityOption, rhs: IPodVideoQualityOption) -> Bool {
        return lhs.id == rhs.id && lhs.height == rhs.height && lhs.directURL == rhs.directURL && lhs.hlsManifestBody == rhs.hlsManifestBody
    }
}

struct IPodResolvedVideoStream {
    let videoId: String
    let url: URL
    let userAgent: String
    let isHLS: Bool
    let audioOnlyURL: URL?
    let audioOnlyUserAgent: String?
    let qualityOptions: [IPodVideoQualityOption]
    let defaultPortraitQuality: IPodVideoQualityOption
    let duration: TimeInterval?
    let hasFullLengthStream: Bool
    let fallbackCandidates: [(url: URL, userAgent: String)]
}

enum IPodVideoResolutionResult {
    case playable(IPodResolvedVideoStream)
    case failed(reason: String)
}

final class IPodVideoLibrary {
    static let shared = IPodVideoLibrary()

    var onVideoArtworkLoaded: ((String, UIImage) -> Void)?

    private(set) var homeFeedVideos: [IPodVideoItem] = []
    private(set) var searchResults: [IPodVideoItem] = []
    private(set) var isSearchingCatalog = false
    private(set) var isFetchingVideos = false
    private(set) var lastFetchWasNetworkError = false

    private let watchHistoryDefaultsKey = "ipod_video_watch_history_v1"
    private let watchedVideoIdsDefaultsKey = "ipod_watched_video_ids_v1"
    private let dismissedVideoIdsDefaultsKey = "ipod_dismissed_video_ids_v1"
    private let suppressedChannelsDefaultsKey = "ipod_suppressed_video_channels_v1"
    private let recentSearchesDefaultsKey = "ipod_video_recent_searches_v1"
    private let impressionStatsDefaultsKey = "ipod_video_impressions_v1"
    private let skippedVideoIdsDefaultsKey = "ipod_video_skipped_ids_v1"
    private let channelSignalsDefaultsKey = "ipod_video_channel_signals_v1"
    private let favoriteFeedLimit = 15
    private let relatedFeedLimit = 20
    private var feedTargetCount: Int { favoriteFeedLimit + relatedFeedLimit }
    private let discoveryQueries = [
        "review teknologi gadget terbaru indonesia",
        "vlog kuliner jalan jalan menarik",
        "dokumenter sains alam fakta menarik",
        "podcast diskusi seru indonesia",
        "tutorial tips kreatif produktif",
        "otomotif review mobil motor indonesia",
        "gaming showcase gameplay menarik",
        "video populer youtube indonesia hari ini"
    ]
    private var discoveryQueryCursor: Int = 0
    private var fetchGeneration: Int = 0
    private var artworkByVideoId: [String: UIImage] = [:]
    private var inFlightArtworkIds = Set<String>()
    private var resolvedStreamCache: [String: (stream: IPodResolvedVideoStream, resolvedAt: Date)] = [:]
    private var cachedVideoItemsById: [String: IPodVideoItem] = [:]
    private let cacheLock = NSLock()
    private let signalLock = NSLock()
    private var sessionSignals: [SessionVideoSignal] = []
    private var impressionRecordedForCurrentSnapshot = false
    private let androidVisitorDataLock = NSLock()
    private var androidVisitorData: String?

    private struct VideoWatchHistoryEntry: Codable {
        let videoId: String
        let title: String
        var channelName: String
        var channelId: String?
        var watchCount: Int
        var lastWatchedAt: TimeInterval
        var totalWatchedSeconds: TimeInterval = 0
        var bestCompletionRatio: Double = 0
        var positiveCompletionCount: Int = 0
        var skipCount: Int = 0
        var rewindCount: Int = 0

        enum CodingKeys: String, CodingKey {
            case videoId, title, channelName, channelId, watchCount, lastWatchedAt
            case totalWatchedSeconds, bestCompletionRatio, positiveCompletionCount, skipCount, rewindCount
        }

        init(
            videoId: String,
            title: String,
            channelName: String,
            channelId: String?,
            watchCount: Int,
            lastWatchedAt: TimeInterval,
            totalWatchedSeconds: TimeInterval = 0,
            bestCompletionRatio: Double = 0,
            positiveCompletionCount: Int = 0,
            skipCount: Int = 0,
            rewindCount: Int = 0
        ) {
            self.videoId = videoId
            self.title = title
            self.channelName = channelName
            self.channelId = channelId
            self.watchCount = watchCount
            self.lastWatchedAt = lastWatchedAt
            self.totalWatchedSeconds = totalWatchedSeconds
            self.bestCompletionRatio = bestCompletionRatio
            self.positiveCompletionCount = positiveCompletionCount
            self.skipCount = skipCount
            self.rewindCount = rewindCount
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            videoId = try c.decode(String.self, forKey: .videoId)
            title = try c.decode(String.self, forKey: .title)
            channelName = try c.decode(String.self, forKey: .channelName)
            channelId = try c.decodeIfPresent(String.self, forKey: .channelId)
            watchCount = try c.decode(Int.self, forKey: .watchCount)
            lastWatchedAt = try c.decode(TimeInterval.self, forKey: .lastWatchedAt)
            totalWatchedSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .totalWatchedSeconds) ?? 0
            bestCompletionRatio = try c.decodeIfPresent(Double.self, forKey: .bestCompletionRatio) ?? 0
            positiveCompletionCount = try c.decodeIfPresent(Int.self, forKey: .positiveCompletionCount) ?? 0
            skipCount = try c.decodeIfPresent(Int.self, forKey: .skipCount) ?? 0
            rewindCount = try c.decodeIfPresent(Int.self, forKey: .rewindCount) ?? 0
        }
    }

    private struct SuppressedChannelEntry: Codable {
        let channelId: String?
        let channelNameKey: String
    }

    private struct VideoSearchQueryEntry: Codable {
        let query: String
        var searchedAt: TimeInterval
    }

    private struct VideoImpressionEntry: Codable {
        var shownCount: Int
        var lastShownAt: TimeInterval
    }

    private struct ChannelSignalEntry: Codable {
        var channelId: String?
        var channelNameKey: String
        var channelName: String
        var watchSeconds: TimeInterval
        var completions: Int
        var skips: Int
        var rewinds: Int
        var lastInteractedAt: TimeInterval
    }

    private struct SessionVideoSignal {
        let videoId: String
        let title: String
        let channelId: String?
        let channelName: String
        let weight: Double
        let timestamp: TimeInterval
    }

    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 10.0
        cfg.timeoutIntervalForResource = 16.0
        cfg.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: cfg)
    }()

    private lazy var thumbnailSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 8.0
        cfg.timeoutIntervalForResource = 12.0
        cfg.httpMaximumConnectionsPerHost = 6
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: cfg)
    }()

    private init() {}

    static func isVideoTrackId(_ trackId: String) -> Bool {
        return trackId.hasPrefix("ytvideo_")
    }

    static func videoId(fromTrackId trackId: String) -> String {
        if trackId.hasPrefix("ytvideo_") {
            return String(trackId.dropFirst("ytvideo_".count))
        }
        return trackId
    }

    var displayTracks: [IPodTrack] {
        let items = isSearchingCatalog ? searchResults : homeFeedVideos
        return items.map { makeTrack(from: $0) }
    }

    var displayPublishedBadges: [String: String] {
        let items = isSearchingCatalog ? searchResults : homeFeedVideos
        var map: [String: String] = [:]
        for item in items where item.duration > 0 {
            if let pub = item.publishedTimeText, !pub.isEmpty {
                map["ytvideo_\(item.videoId)"] = pub
            }
        }
        return map
    }

    var allFeedTracks: [IPodTrack] {
        return displayTracks
    }

    func videoItem(forTrackId trackId: String) -> IPodVideoItem? {
        let vid = Self.videoId(fromTrackId: trackId)
        if let f = homeFeedVideos.first(where: { $0.videoId == vid }) { return f }
        if let s = searchResults.first(where: { $0.videoId == vid }) { return s }
        cacheLock.lock()
        let cached = cachedVideoItemsById[vid]
        cacheLock.unlock()
        return cached
    }

    func cachedArtwork(for videoId: String) -> UIImage? {
        cacheLock.lock()
        let img = artworkByVideoId[videoId]
        cacheLock.unlock()
        return img
    }

    func cachedResolvedStream(for track: IPodTrack) -> IPodResolvedVideoStream? {
        let vid = Self.videoId(fromTrackId: track.id)
        cacheLock.lock()
        let cached = resolvedStreamCache[vid]
        cacheLock.unlock()
        guard let entry = cached,
              Date().timeIntervalSince(entry.resolvedAt) < 3600 else {
            return nil
        }
        if let components = URLComponents(url: entry.stream.url, resolvingAgainstBaseURL: false),
           let expireStr = components.queryItems?.first(where: { $0.name == "expire" })?.value,
           let expireTs = Double(expireStr),
           expireTs - Date().timeIntervalSince1970 < 240 {
            return nil
        }
        return entry.stream
    }

    func invalidateCachedStream(for track: IPodTrack) {
        let vid = Self.videoId(fromTrackId: track.id)
        cacheLock.lock()
        resolvedStreamCache.removeValue(forKey: vid)
        cacheLock.unlock()
    }

    @discardableResult
    func removeVideoTrack(_ track: IPodTrack) -> Bool {
        let vid = Self.videoId(fromTrackId: track.id)
        let matchedItem = videoItem(forTrackId: track.id)
        let targetChannelId = matchedItem?.channelId
        let targetChannelName = matchedItem?.channelName ?? track.artist
        var removed = false
        if let idx = homeFeedVideos.firstIndex(where: { $0.videoId == vid }) {
            homeFeedVideos.remove(at: idx)
            removed = true
        }
        if let sIdx = searchResults.firstIndex(where: { $0.videoId == vid }) {
            searchResults.remove(at: sIdx)
            removed = true
        }
        if !vid.isEmpty {
            markVideoDismissed(vid)
            suppressChannel(channelId: targetChannelId, channelName: targetChannelName)
        }
        return removed
    }

    @discardableResult
    func restoreMainCatalogAfterSearch() -> Bool {
        isSearchingCatalog = false
        isFetchingVideos = false
        searchResults = []
        lastFetchWasNetworkError = false
        loadArtworksAsync(for: homeFeedVideos)
        return !homeFeedVideos.isEmpty
    }

    func ensureArtworkLoaded(for track: IPodTrack) {
        let vid = Self.videoId(fromTrackId: track.id)
        guard !vid.isEmpty else { return }
        if let item = videoItem(forTrackId: track.id) {
            loadArtworksAsync(for: [item])
        } else {
            let synthetic = IPodVideoItem(
                videoId: vid,
                title: track.title,
                channelName: track.artist,
                duration: track.duration,
                thumbnailURL: "https://i.ytimg.com/vi/\(vid)/hqdefault.jpg"
            )
            loadArtworksAsync(for: [synthetic])
        }
    }

    // MARK: - Watch History, Implicit Engagement & Ranking Signals
    func recordVideoWatch(track: IPodTrack, recordAsFavorite: Bool = true) {
        guard Self.isVideoTrackId(track.id) else { return }
        let vid = Self.videoId(fromTrackId: track.id)
        guard !vid.isEmpty else { return }

        signalLock.lock()
        defer { signalLock.unlock() }

        markVideoWatchedUnlocked(vid)
        clearImpressionUnlocked(vid)

        guard recordAsFavorite else { return }
        undismissVideoUnlocked(vid)
        unskipVideoUnlocked(vid)

        let matchedChannelId = videoItem(forTrackId: track.id)?.channelId
        unsuppressChannelUnlocked(channelId: matchedChannelId, channelName: track.artist)

        var history = loadWatchHistoryUnlocked()
        let now = Date().timeIntervalSince1970
        if let idx = history.firstIndex(where: { $0.videoId == vid }) {
            history[idx].watchCount += 1
            history[idx].lastWatchedAt = now
            if let cid = matchedChannelId, !cid.isEmpty {
                history[idx].channelId = cid
            }
        } else {
            history.append(VideoWatchHistoryEntry(
                videoId: vid,
                title: track.title,
                channelName: track.artist,
                channelId: matchedChannelId,
                watchCount: 1,
                lastWatchedAt: now
            ))
        }
        if history.count > 40 {
            history.sort { $0.lastWatchedAt > $1.lastWatchedAt }
            history = Array(history.prefix(40))
        }
        saveWatchHistoryUnlocked(history)
    }

    func recordVideoEngagement(
        track: IPodTrack,
        watchedSeconds: TimeInterval,
        duration: TimeInterval,
        didReachEnd: Bool,
        didRewind: Bool,
        isExplicitFavoriteSeed: Bool
    ) {
        guard Self.isVideoTrackId(track.id) else { return }
        let vid = Self.videoId(fromTrackId: track.id)
        guard !vid.isEmpty else { return }

        let safeWatched = max(0, watchedSeconds)
        let ratio = duration > 0 ? min(1.0, safeWatched / duration) : (didReachEnd ? 1.0 : 0.0)
        let isPositiveCompletion = didReachEnd || ratio >= 0.60 || (duration <= 0 && safeWatched >= 90)
        let isMeaningfulWatch = isPositiveCompletion || didRewind || safeWatched >= 25.0 || ratio >= 0.30
        guard isMeaningfulWatch || safeWatched >= 3.0 else { return }

        signalLock.lock()
        defer { signalLock.unlock() }

        let matchedItem = videoItem(forTrackId: track.id)
        let matchedChannelId = matchedItem?.channelId
        let now = Date().timeIntervalSince1970

        clearImpressionUnlocked(vid)
        if isMeaningfulWatch {
            unskipVideoUnlocked(vid)
            undismissVideoUnlocked(vid)
            unsuppressChannelUnlocked(channelId: matchedChannelId, channelName: track.artist)
        }

        // Real-time session weight: strong positive if completed/rewound, modest positive if watched partially.
        var sessionWeight = 0.0
        if isPositiveCompletion {
            sessionWeight = didRewind ? 2.4 : 2.0
        } else if didRewind || ratio >= 0.35 || safeWatched >= 45.0 {
            sessionWeight = 1.2
        } else if safeWatched >= 15.0 {
            sessionWeight = 0.55
        }
        if sessionWeight > 0 {
            pushSessionSignalUnlocked(SessionVideoSignal(
                videoId: vid,
                title: track.title,
                channelId: matchedChannelId,
                channelName: track.artist,
                weight: sessionWeight,
                timestamp: now
            ))
        }

        updateChannelSignalUnlocked(
            channelId: matchedChannelId,
            channelName: track.artist,
            watchDelta: safeWatched,
            completionsDelta: isPositiveCompletion ? 1 : 0,
            skipsDelta: 0,
            rewindsDelta: didRewind ? 1 : 0,
            now: now
        )

        var history = loadWatchHistoryUnlocked()
        if let idx = history.firstIndex(where: { $0.videoId == vid }) {
            history[idx].totalWatchedSeconds += safeWatched
            history[idx].bestCompletionRatio = max(history[idx].bestCompletionRatio, ratio)
            if isPositiveCompletion {
                history[idx].positiveCompletionCount += 1
            }
            if didRewind {
                history[idx].rewindCount += 1
            }
            history[idx].lastWatchedAt = max(history[idx].lastWatchedAt, now)
            if let cid = matchedChannelId, !cid.isEmpty {
                history[idx].channelId = cid
            }
            saveWatchHistoryUnlocked(history)
        } else if isExplicitFavoriteSeed || isPositiveCompletion || safeWatched >= 45.0 {
            history.append(VideoWatchHistoryEntry(
                videoId: vid,
                title: track.title,
                channelName: track.artist,
                channelId: matchedChannelId,
                watchCount: 1,
                lastWatchedAt: now,
                totalWatchedSeconds: safeWatched,
                bestCompletionRatio: ratio,
                positiveCompletionCount: isPositiveCompletion ? 1 : 0,
                skipCount: 0,
                rewindCount: didRewind ? 1 : 0
            ))
            if history.count > 40 {
                history.sort { $0.lastWatchedAt > $1.lastWatchedAt }
                history = Array(history.prefix(40))
            }
            saveWatchHistoryUnlocked(history)
        }
    }

    func recordVideoQuickSkip(track: IPodTrack, watchedSeconds: TimeInterval, duration: TimeInterval) {
        guard Self.isVideoTrackId(track.id) else { return }
        let vid = Self.videoId(fromTrackId: track.id)
        guard !vid.isEmpty else { return }

        let safeWatched = max(0, watchedSeconds)
        let ratio = duration > 0 ? (safeWatched / duration) : 0.0
        let isQuickSkip = safeWatched < 20.0 && (duration <= 0 ? safeWatched < 12.0 : ratio < 0.15)
        guard isQuickSkip else { return }

        signalLock.lock()
        defer { signalLock.unlock() }

        let matchedChannelId = videoItem(forTrackId: track.id)?.channelId
        let now = Date().timeIntervalSince1970

        markVideoSkippedUnlocked(vid)
        pushSessionSignalUnlocked(SessionVideoSignal(
            videoId: vid,
            title: track.title,
            channelId: matchedChannelId,
            channelName: track.artist,
            weight: -1.6,
            timestamp: now
        ))

        updateChannelSignalUnlocked(
            channelId: matchedChannelId,
            channelName: track.artist,
            watchDelta: 0,
            completionsDelta: 0,
            skipsDelta: 1,
            rewindsDelta: 0,
            now: now
        )

        var history = loadWatchHistoryUnlocked()
        if let idx = history.firstIndex(where: { $0.videoId == vid }) {
            history[idx].skipCount += 1
            saveWatchHistoryUnlocked(history)
        }
    }

    func recordVideoSearchQuery(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return }

        signalLock.lock()
        defer { signalLock.unlock() }

        let now = Date().timeIntervalSince1970
        var list = loadRecentSearchQueriesUnlocked()
        let key = trimmed.lowercased()
        list.removeAll { $0.query.lowercased() == key }
        list.insert(VideoSearchQueryEntry(query: trimmed, searchedAt: now), at: 0)
        if list.count > 10 {
            list = Array(list.prefix(10))
        }
        saveRecentSearchQueriesUnlocked(list)
    }

    func recordCurrentFeedImpressionsIfNeeded(maxCount: Int = 24) {
        signalLock.lock()
        defer { signalLock.unlock() }
        guard !impressionRecordedForCurrentSnapshot, !isSearchingCatalog, !homeFeedVideos.isEmpty else { return }
        impressionRecordedForCurrentSnapshot = true

        let now = Date().timeIntervalSince1970
        var stats = loadImpressionStatsUnlocked()
        for item in homeFeedVideos.prefix(maxCount) {
            var entry = stats[item.videoId] ?? VideoImpressionEntry(shownCount: 0, lastShownAt: now)
            entry.shownCount = min(20, entry.shownCount + 1)
            entry.lastShownAt = now
            stats[item.videoId] = entry
        }
        if stats.count > 400 {
            let sortedKeys = stats.sorted { $0.value.lastShownAt > $1.value.lastShownAt }.prefix(320)
            stats = Dictionary(uniqueKeysWithValues: sortedKeys.map { ($0.key, $0.value) })
        }
        saveImpressionStatsUnlocked(stats)
    }

    private func pushSessionSignalUnlocked(_ signal: SessionVideoSignal) {
        sessionSignals.removeAll { $0.videoId == signal.videoId }
        sessionSignals.insert(signal, at: 0)
        if sessionSignals.count > 10 {
            sessionSignals = Array(sessionSignals.prefix(10))
        }
    }

    private func loadWatchedVideoIds() -> [String] {
        return UserDefaults.standard.stringArray(forKey: watchedVideoIdsDefaultsKey) ?? []
    }

    private func markVideoWatchedUnlocked(_ videoId: String) {
        guard !videoId.isEmpty else { return }
        var ids = loadWatchedVideoIds()
        ids.removeAll { $0 == videoId }
        ids.insert(videoId, at: 0)
        if ids.count > 300 {
            ids = Array(ids.prefix(300))
        }
        UserDefaults.standard.set(ids, forKey: watchedVideoIdsDefaultsKey)
    }

    private func loadDismissedVideoIds() -> [String] {
        return UserDefaults.standard.stringArray(forKey: dismissedVideoIdsDefaultsKey) ?? []
    }

    private func markVideoDismissed(_ videoId: String) {
        guard !videoId.isEmpty else { return }
        var ids = loadDismissedVideoIds()
        ids.removeAll { $0 == videoId }
        ids.insert(videoId, at: 0)
        if ids.count > 300 {
            ids = Array(ids.prefix(300))
        }
        UserDefaults.standard.set(ids, forKey: dismissedVideoIdsDefaultsKey)
    }

    private func undismissVideoUnlocked(_ videoId: String) {
        guard !videoId.isEmpty else { return }
        var ids = loadDismissedVideoIds()
        let before = ids.count
        ids.removeAll { $0 == videoId }
        if ids.count != before {
            UserDefaults.standard.set(ids, forKey: dismissedVideoIdsDefaultsKey)
        }
    }

    private func loadSkippedVideoIdsUnlocked() -> [String] {
        return UserDefaults.standard.stringArray(forKey: skippedVideoIdsDefaultsKey) ?? []
    }

    private func markVideoSkippedUnlocked(_ videoId: String) {
        guard !videoId.isEmpty else { return }
        var ids = loadSkippedVideoIdsUnlocked()
        ids.removeAll { $0 == videoId }
        ids.insert(videoId, at: 0)
        if ids.count > 150 {
            ids = Array(ids.prefix(150))
        }
        UserDefaults.standard.set(ids, forKey: skippedVideoIdsDefaultsKey)
    }

    private func unskipVideoUnlocked(_ videoId: String) {
        guard !videoId.isEmpty else { return }
        var ids = loadSkippedVideoIdsUnlocked()
        let before = ids.count
        ids.removeAll { $0 == videoId }
        if ids.count != before {
            UserDefaults.standard.set(ids, forKey: skippedVideoIdsDefaultsKey)
        }
    }

    private func loadRecentSearchQueriesUnlocked() -> [VideoSearchQueryEntry] {
        guard let data = UserDefaults.standard.data(forKey: recentSearchesDefaultsKey),
              let list = try? JSONDecoder().decode([VideoSearchQueryEntry].self, from: data) else {
            return []
        }
        return list
    }

    private func saveRecentSearchQueriesUnlocked(_ list: [VideoSearchQueryEntry]) {
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: recentSearchesDefaultsKey)
        }
    }

    private func loadImpressionStatsUnlocked() -> [String: VideoImpressionEntry] {
        guard let data = UserDefaults.standard.data(forKey: impressionStatsDefaultsKey),
              let dict = try? JSONDecoder().decode([String: VideoImpressionEntry].self, from: data) else {
            return [:]
        }
        return dict
    }

    private func saveImpressionStatsUnlocked(_ dict: [String: VideoImpressionEntry]) {
        if let data = try? JSONEncoder().encode(dict) {
            UserDefaults.standard.set(data, forKey: impressionStatsDefaultsKey)
        }
    }

    private func clearImpressionUnlocked(_ videoId: String) {
        guard !videoId.isEmpty else { return }
        var stats = loadImpressionStatsUnlocked()
        if stats.removeValue(forKey: videoId) != nil {
            saveImpressionStatsUnlocked(stats)
        }
    }

    private func canonicalChannelKey(channelId: String?, channelName: String) -> (key: String, cleanId: String?, cleanName: String)? {
        let trimmed = channelName.trimmingCharacters(in: .whitespacesAndNewlines)
        let isCleanName = !trimmed.isEmpty && trimmed.lowercased() != "youtube" && !isMetricsOrDateText(trimmed)
        let cleanCid = (channelId?.hasPrefix("UC") == true) ? channelId : nil
        guard isCleanName || cleanCid != nil else { return nil }
        let resolvedName = isCleanName ? trimmed : "YouTube"
        let key = cleanCid ?? resolvedName.lowercased()
        return (key: key, cleanId: cleanCid, cleanName: resolvedName)
    }

    private func loadChannelSignalsUnlocked() -> [String: ChannelSignalEntry] {
        guard let data = UserDefaults.standard.data(forKey: channelSignalsDefaultsKey),
              let dict = try? JSONDecoder().decode([String: ChannelSignalEntry].self, from: data) else {
            return [:]
        }
        return dict
    }

    private func saveChannelSignalsUnlocked(_ dict: [String: ChannelSignalEntry]) {
        if let data = try? JSONEncoder().encode(dict) {
            UserDefaults.standard.set(data, forKey: channelSignalsDefaultsKey)
        }
    }

    private func updateChannelSignalUnlocked(
        channelId: String?,
        channelName: String,
        watchDelta: TimeInterval,
        completionsDelta: Int,
        skipsDelta: Int,
        rewindsDelta: Int,
        now: TimeInterval
    ) {
        guard let info = canonicalChannelKey(channelId: channelId, channelName: channelName) else { return }
        var dict = loadChannelSignalsUnlocked()
        let nameKey = info.cleanName.lowercased()
        var existingKey = info.key
        if dict[existingKey] == nil && info.cleanId != nil && nameKey != "youtube" && dict[nameKey] != nil {
            if let legacy = dict.removeValue(forKey: nameKey) {
                dict[existingKey] = legacy
            }
        }
        var entry = dict[existingKey] ?? ChannelSignalEntry(
            channelId: info.cleanId,
            channelNameKey: nameKey,
            channelName: info.cleanName,
            watchSeconds: 0,
            completions: 0,
            skips: 0,
            rewinds: 0,
            lastInteractedAt: now
        )
        if entry.channelId == nil, let cid = info.cleanId {
            entry.channelId = cid
        }
        if entry.channelName == "YouTube" && info.cleanName != "YouTube" {
            entry.channelName = info.cleanName
            entry.channelNameKey = info.cleanName.lowercased()
        }
        entry.watchSeconds = min(72000, entry.watchSeconds + max(0, watchDelta))
        entry.completions += max(0, completionsDelta)
        entry.skips += max(0, skipsDelta)
        entry.rewinds += max(0, rewindsDelta)
        entry.lastInteractedAt = now
        dict[existingKey] = entry

        if dict.count > 120 {
            let trimmed = dict.sorted { $0.value.lastInteractedAt > $1.value.lastInteractedAt }.prefix(100)
            dict = Dictionary(uniqueKeysWithValues: trimmed.map { ($0.key, $0.value) })
        }
        saveChannelSignalsUnlocked(dict)
    }

    private func channelAffinityScore(
        channelId: String?,
        channelName: String,
        channelSignals: [String: ChannelSignalEntry]
    ) -> Double {
        let cleanCid = (channelId?.hasPrefix("UC") == true) ? channelId : nil
        let nameKey = channelName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var matched: ChannelSignalEntry?
        if let cid = cleanCid {
            matched = channelSignals[cid]
        }
        if matched == nil && !nameKey.isEmpty && nameKey != "youtube" {
            matched = channelSignals[nameKey] ?? channelSignals.values.first { $0.channelNameKey == nameKey }
        }
        guard let sig = matched else { return 0 }
        let minutesBoost = min(4.8, log1p(sig.watchSeconds / 60.0) * 1.1)
        let completionBoost = Double(sig.completions) * 0.9
        let rewindBoost = Double(sig.rewinds) * 0.45
        let skipPenalty = Double(sig.skips) * 1.35
        return minutesBoost + completionBoost + rewindBoost - skipPenalty
    }

    private func loadSuppressedChannels() -> [SuppressedChannelEntry] {
        guard let data = UserDefaults.standard.data(forKey: suppressedChannelsDefaultsKey),
              let list = try? JSONDecoder().decode([SuppressedChannelEntry].self, from: data) else {
            return []
        }
        return list
    }

    private func saveSuppressedChannels(_ list: [SuppressedChannelEntry]) {
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: suppressedChannelsDefaultsKey)
        }
    }

    private func suppressChannel(channelId: String?, channelName: String) {
        let trimmed = channelName.trimmingCharacters(in: .whitespacesAndNewlines)
        let nameKey: String
        if !trimmed.isEmpty && trimmed.lowercased() != "youtube" && !isMetricsOrDateText(trimmed) {
            nameKey = trimmed.lowercased()
        } else {
            nameKey = ""
        }
        let cleanCid = (channelId?.hasPrefix("UC") == true) ? channelId : nil
        guard cleanCid != nil || !nameKey.isEmpty else { return }

        var list = loadSuppressedChannels()
        list.removeAll { entry in
            (cleanCid != nil && entry.channelId == cleanCid)
                || (!nameKey.isEmpty && entry.channelNameKey == nameKey)
        }
        list.insert(SuppressedChannelEntry(channelId: cleanCid, channelNameKey: nameKey), at: 0)
        if list.count > 100 {
            list = Array(list.prefix(100))
        }
        saveSuppressedChannels(list)
    }

    private func unsuppressChannelUnlocked(channelId: String?, channelName: String) {
        let trimmed = channelName.trimmingCharacters(in: .whitespacesAndNewlines)
        let nameKey = trimmed.lowercased()
        let cleanCid = (channelId?.hasPrefix("UC") == true) ? channelId : nil
        var list = loadSuppressedChannels()
        let before = list.count
        list.removeAll { entry in
            (cleanCid != nil && entry.channelId == cleanCid)
                || (!nameKey.isEmpty && nameKey != "youtube" && entry.channelNameKey == nameKey)
        }
        if list.count != before {
            saveSuppressedChannels(list)
        }
    }

    private func matchesSuppressedChannel(
        channelId: String?,
        channelName: String,
        suppressed: [SuppressedChannelEntry]
    ) -> Bool {
        guard !suppressed.isEmpty else { return false }
        let cleanCid = (channelId?.hasPrefix("UC") == true) ? channelId : nil
        let nameKey = channelName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return suppressed.contains { entry in
            if let cid = cleanCid, let suppressedCid = entry.channelId, cid == suppressedCid {
                return true
            }
            if !nameKey.isEmpty && nameKey != "youtube" && !entry.channelNameKey.isEmpty && entry.channelNameKey == nameKey {
                return true
            }
            return false
        }
    }

    private struct FavoriteChannelSeed {
        let channelId: String?
        let channelName: String
        let score: Double
    }

    private func engagementScore(for entry: VideoWatchHistoryEntry, now: TimeInterval) -> Double {
        let days = max(0.0, (now - entry.lastWatchedAt) / 86400.0)
        let recency = max(0.0, 2.5 - days * 0.25)
        let watchMinutes = min(3.5, log1p(entry.totalWatchedSeconds / 60.0) * 0.9)
        let completionBoost = entry.bestCompletionRatio * 2.2 + Double(entry.positiveCompletionCount) * 1.4
        let rewindBoost = Double(entry.rewindCount) * 0.6
        let skipPenalty = Double(entry.skipCount) * 1.8
        return Double(entry.watchCount) * 2.0 + recency + watchMinutes + completionBoost + rewindBoost - skipPenalty
    }

    private func topFavoriteChannels(maxCount: Int) -> [FavoriteChannelSeed] {
        signalLock.lock()
        let history = loadWatchHistoryUnlocked()
        let channelSignals = loadChannelSignalsUnlocked()
        signalLock.unlock()

        guard !history.isEmpty || !channelSignals.isEmpty else { return [] }
        let suppressed = loadSuppressedChannels()
        let now = Date().timeIntervalSince1970
        var byKey: [String: (cid: String?, name: String, score: Double)] = [:]

        for entry in history {
            if matchesSuppressedChannel(channelId: entry.channelId, channelName: entry.channelName, suppressed: suppressed) {
                continue
            }
            guard let info = canonicalChannelKey(channelId: entry.channelId, channelName: entry.channelName) else { continue }
            let entryScore = engagementScore(for: entry, now: now)
            if var existing = byKey[info.key] {
                existing.score += entryScore
                if existing.cid == nil, let cid = info.cleanId {
                    existing.cid = cid
                }
                if existing.name == "YouTube" && info.cleanName != "YouTube" {
                    existing.name = info.cleanName
                }
                byKey[info.key] = existing
            } else {
                byKey[info.key] = (cid: info.cleanId, name: info.cleanName, score: entryScore)
            }
        }

        for (key, sig) in channelSignals {
            if matchesSuppressedChannel(channelId: sig.channelId, channelName: sig.channelName, suppressed: suppressed) {
                continue
            }
            let days = max(0.0, (now - sig.lastInteractedAt) / 86400.0)
            let sigBonus = min(4.5, log1p(sig.watchSeconds / 60.0) * 1.0)
                + Double(sig.completions) * 1.1
                + Double(sig.rewinds) * 0.4
                - Double(sig.skips) * 1.4
                + max(0.0, 1.5 - days * 0.2)
            guard sigBonus > 0.2 else { continue }
            if var existing = byKey[key] {
                existing.score += sigBonus
                byKey[key] = existing
            } else if sig.completions > 0 || sig.watchSeconds >= 60 {
                byKey[key] = (cid: sig.channelId, name: sig.channelName, score: sigBonus)
            }
        }

        let sorted = byKey.values
            .filter { $0.score > 0.1 }
            .sorted { $0.score > $1.score }
            .prefix(maxCount)
            .map { FavoriteChannelSeed(channelId: $0.cid, channelName: $0.name, score: $0.score) }
        return Array(sorted)
    }

    private func topWatchSeeds(maxCount: Int) -> [VideoWatchHistoryEntry] {
        signalLock.lock()
        let history = loadWatchHistoryUnlocked()
        let skipped = Set(loadSkippedVideoIdsUnlocked())
        signalLock.unlock()

        guard !history.isEmpty else { return [] }
        let dismissed = Set(loadDismissedVideoIds())
        let suppressed = loadSuppressedChannels()
        let now = Date().timeIntervalSince1970
        let eligible = history.filter { entry in
            !dismissed.contains(entry.videoId)
                && !skipped.contains(entry.videoId)
                && !matchesSuppressedChannel(channelId: entry.channelId, channelName: entry.channelName, suppressed: suppressed)
        }
        let ranked = eligible.sorted { lhs, rhs in
            return engagementScore(for: lhs, now: now) > engagementScore(for: rhs, now: now)
        }
        return Array(ranked.prefix(maxCount))
    }

    private func loadWatchHistoryUnlocked() -> [VideoWatchHistoryEntry] {
        guard let data = UserDefaults.standard.data(forKey: watchHistoryDefaultsKey),
              let list = try? JSONDecoder().decode([VideoWatchHistoryEntry].self, from: data) else {
            return []
        }
        return list
    }

    private func saveWatchHistoryUnlocked(_ list: [VideoWatchHistoryEntry]) {
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: watchHistoryDefaultsKey)
        }
    }

    private static let topicStopwords: Set<String> = [
        "yang", "dan", "ini", "itu", "untuk", "dari", "dengan", "pada", "adalah", "atau", "ke", "di", "saat", "lagi",
        "the", "and", "for", "with", "from", "this", "that", "official", "video", "live", "full", "new", "terbaru",
        "part", "eps", "episode", "vlog", "youtube", "shorts", "hd", "4k", "2024", "2025", "2026", "hari", "cara",
        "tips", "bikin", "buat", "jadi", "sama", "banget", "paling", "cuma", "bisa", "harus", "tidak", "bukan"
    ]

    private func topicTokens(from text: String) -> Set<String> {
        let lower = text.lowercased()
        let parts = lower.components(separatedBy: CharacterSet.alphanumerics.inverted)
        var tokens = Set<String>()
        for p in parts where p.count >= 3 && !Self.topicStopwords.contains(p) {
            tokens.insert(p)
        }
        return tokens
    }

    private func buildTopicWeightProfileUnlocked(
        history: [VideoWatchHistoryEntry],
        searches: [VideoSearchQueryEntry],
        session: [SessionVideoSignal]
    ) -> [String: Double] {
        let now = Date().timeIntervalSince1970
        var weights: [String: Double] = [:]

        for entry in history.prefix(20) {
            let quality = max(0.2, min(3.0, entry.bestCompletionRatio * 2.0 + Double(entry.positiveCompletionCount) * 0.8 - Double(entry.skipCount) * 1.0))
            for tok in topicTokens(from: entry.title) {
                weights[tok, default: 0] += quality
            }
        }
        for (idx, q) in searches.prefix(6).enumerated() {
            let days = max(0.0, (now - q.searchedAt) / 86400.0)
            let boost = max(0.5, 2.6 - Double(idx) * 0.35 - days * 0.25)
            for tok in topicTokens(from: q.query) {
                weights[tok, default: 0] += boost
            }
        }
        for (idx, sig) in session.enumerated() {
            let recencyFactor = max(0.35, 1.0 - Double(idx) * 0.1)
            for tok in topicTokens(from: sig.title) {
                weights[tok, default: 0] += sig.weight * recencyFactor
            }
        }
        return weights
    }

    private func freshnessScore(from publishedTimeText: String?) -> Double {
        guard let raw = publishedTimeText?.lowercased(), !raw.isEmpty else { return 0 }
        if raw.contains("menit") || raw.contains("minute") || raw.contains("detik") || raw.contains("second") {
            return 1.3
        }
        if raw.contains("jam") || raw.contains("hour") {
            return 1.0
        }
        if raw.contains("hari") || raw.contains("day") {
            return 0.55
        }
        return 0
    }

    private func recommendationScore(
        for item: IPodVideoItem,
        watchedIds: Set<String>,
        skippedIds: Set<String>,
        impressions: [String: VideoImpressionEntry],
        channelSignals: [String: ChannelSignalEntry],
        topicWeights: [String: Double],
        sessionSignals: [SessionVideoSignal],
        baseOrderBonus: Double = 0,
        jitterRange: ClosedRange<Double>? = nil
    ) -> Double {
        var score = baseOrderBonus
        score += watchedIds.contains(item.videoId) ? -4.2 : 3.0
        if skippedIds.contains(item.videoId) {
            score -= 5.5
        }
        if let imp = impressions[item.videoId], imp.shownCount > 0 {
            score -= Double(min(imp.shownCount, 8)) * 1.35
        }
        score += channelAffinityScore(channelId: item.channelId, channelName: item.channelName, channelSignals: channelSignals)

        let titleTokens = topicTokens(from: item.title)
        if !titleTokens.isEmpty && !topicWeights.isEmpty {
            var topicMatch = 0.0
            for tok in titleTokens {
                topicMatch += topicWeights[tok] ?? 0
            }
            score += min(4.5, max(-3.0, topicMatch * 0.55))
        }

        // Real-time session channel boost or skip penalty
        let itemCid = (item.channelId?.hasPrefix("UC") == true) ? item.channelId : nil
        let itemCName = item.channelName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for (idx, sig) in sessionSignals.prefix(6).enumerated() {
            let sameCid = (itemCid != nil && sig.channelId == itemCid)
            let sameName = (!itemCName.isEmpty && itemCName != "youtube" && sig.channelName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == itemCName)
            if sameCid || sameName {
                score += sig.weight * max(0.3, 0.9 - Double(idx) * 0.12)
            }
        }

        score += freshnessScore(from: item.publishedTimeText)
        if let j = jitterRange {
            score += Double.random(in: j)
        }
        return score
    }

    private func diversifyAndSelect(
        candidates: [IPodVideoItem],
        scoredById: [String: Double],
        limit: Int,
        maxConsecutiveSameChannel: Int = 1,
        maxPerChannel: Int = 2
    ) -> [IPodVideoItem] {
        guard !candidates.isEmpty, limit > 0 else { return [] }
        let sorted = candidates.sorted { (scoredById[$0.videoId] ?? 0) > (scoredById[$1.videoId] ?? 0) }
        var remaining = sorted
        var selected: [IPodVideoItem] = []
        var channelCounts: [String: Int] = [:]
        var consecutiveChannelKey: String?
        var consecutiveCount = 0

        func channelKey(_ item: IPodVideoItem) -> String {
            if let cid = item.channelId, cid.hasPrefix("UC") { return cid }
            let clean = item.channelName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return (!clean.isEmpty && clean != "youtube") ? clean : item.videoId
        }

        // Pass 1: respect both per-channel cap and consecutive diversity
        while selected.count < limit && !remaining.isEmpty {
            var pickedIdx: Int?
            for idx in remaining.indices {
                let cKey = channelKey(remaining[idx])
                if (channelCounts[cKey] ?? 0) >= maxPerChannel { continue }
                if cKey == consecutiveChannelKey && consecutiveCount >= maxConsecutiveSameChannel { continue }
                pickedIdx = idx
                break
            }
            guard let idx = pickedIdx else { break }
            let item = remaining.remove(at: idx)
            let cKey = channelKey(item)
            selected.append(item)
            channelCounts[cKey] = (channelCounts[cKey] ?? 0) + 1
            if cKey == consecutiveChannelKey {
                consecutiveCount += 1
            } else {
                consecutiveChannelKey = cKey
                consecutiveCount = 1
            }
        }

        // Pass 2: relax consecutive constraint if slots remain
        if selected.count < limit && !remaining.isEmpty {
            for item in remaining where selected.count < limit {
                selected.append(item)
            }
        }
        return selected
    }

    func refreshFeed(isManualRefresh: Bool = false, completion: @escaping (Bool) -> Void) {
        if isManualRefresh {
            recordCurrentFeedImpressionsIfNeeded()
        }

        isSearchingCatalog = false
        isFetchingVideos = true
        lastFetchWasNetworkError = false
        fetchGeneration += 1
        let activeGen = fetchGeneration

        signalLock.lock()
        let watchedIds = Set(loadWatchedVideoIds())
        let skippedIds = Set(loadSkippedVideoIdsUnlocked())
        let impressions = loadImpressionStatsUnlocked()
        let channelSignals = loadChannelSignalsUnlocked()
        let recentSearches = loadRecentSearchQueriesUnlocked()
        let historySnapshot = loadWatchHistoryUnlocked()
        let sessionSnapshot = sessionSignals
        signalLock.unlock()

        let dismissedIds = Set(loadDismissedVideoIds())
        let suppressedChannels = loadSuppressedChannels()
        let topicWeights = buildTopicWeightProfileUnlocked(
            history: historySnapshot,
            searches: recentSearches,
            session: sessionSnapshot
        )

        func isAllowedRecommendation(_ item: IPodVideoItem) -> Bool {
            if dismissedIds.contains(item.videoId) { return false }
            if matchesSuppressedChannel(channelId: item.channelId, channelName: item.channelName, suppressed: suppressedChannels) {
                return false
            }
            return true
        }

        var favoriteChannels = topFavoriteChannels(maxCount: 8)
        if isManualRefresh && favoriteChannels.count > 1 {
            let head = Array(favoriteChannels.prefix(2))
            let tail = Array(favoriteChannels.dropFirst(2)).shuffled()
            favoriteChannels = isManualRefresh ? (head + tail).shuffled() : favoriteChannels
        }
        if favoriteChannels.count > 6 {
            favoriteChannels = Array(favoriteChannels.prefix(6))
        }

        var seedPool = topWatchSeeds(maxCount: 8)
        if isManualRefresh && seedPool.count > 2 {
            seedPool = seedPool.shuffled()
        }
        let seeds = Array(seedPool.prefix(3))

        var searchSeedQueries: [String] = []
        if !recentSearches.isEmpty {
            let candidateSearches = isManualRefresh
                ? Array(recentSearches.prefix(5)).shuffled()
                : Array(recentSearches.prefix(3))
            searchSeedQueries = candidateSearches.prefix(2).map { $0.query }
        }

        var pickedQueries: [String] = []
        if isManualRefresh {
            discoveryQueryCursor = (discoveryQueryCursor + 1) % discoveryQueries.count
        }
        let discoveryNeeded = searchSeedQueries.isEmpty ? 3 : 2
        let queryBatch = min(discoveryNeeded, discoveryQueries.count)
        for offset in 0..<queryBatch {
            let idx = (discoveryQueryCursor + offset) % discoveryQueries.count
            pickedQueries.append(discoveryQueries[idx])
        }
        discoveryQueryCursor = (discoveryQueryCursor + 2) % discoveryQueries.count
        let combinedQueries = Array((searchSeedQueries + pickedQueries).shuffled())
        let searchQueryLowerSet = Set(searchSeedQueries.map { $0.lowercased() })

        let group = DispatchGroup()
        let lock = NSLock()
        var channelItemsById: [String: IPodVideoItem] = [:]
        var priorityItems: [IPodVideoItem] = []
        var searchDiscoveryItems: [IPodVideoItem] = []
        var generalDiscoveryItems: [IPodVideoItem] = []
        var anyHTTP200 = false

        for channel in favoriteChannels {
            group.enter()
            fetchChannelLatestVideos(channel: channel) { items, ok200 in
                lock.lock()
                if ok200 { anyHTTP200 = true }
                for item in items.prefix(14) where isAllowedRecommendation(item) {
                    if channelItemsById[item.videoId] == nil {
                        channelItemsById[item.videoId] = item
                    }
                }
                lock.unlock()
                group.leave()
            }
        }

        if !seeds.isEmpty {
            let seedIds = Set(seeds.map { $0.videoId })
            for seed in seeds {
                group.enter()
                fetchRelatedVideosRaw(videoId: seed.videoId) { related, ok200 in
                    let filtered = related.filter { !seedIds.contains($0.videoId) && isAllowedRecommendation($0) }
                    lock.lock()
                    if ok200 { anyHTTP200 = true }
                    priorityItems.append(contentsOf: filtered)
                    lock.unlock()
                    group.leave()
                }
            }
        }

        for q in combinedQueries {
            group.enter()
            performSearchRequest(query: q) { items, ok200 in
                let filtered = items.filter { isAllowedRecommendation($0) }
                let fromUserSearch = searchQueryLowerSet.contains(q.lowercased())
                lock.lock()
                if ok200 { anyHTTP200 = true }
                if fromUserSearch {
                    searchDiscoveryItems.append(contentsOf: filtered)
                } else {
                    generalDiscoveryItems.append(contentsOf: filtered)
                }
                lock.unlock()
                group.leave()
            }
        }

        group.notify(queue: .global(qos: .userInitiated)) { [weak self] in
            guard let self = self else {
                DispatchQueue.main.async { completion(false) }
                return
            }

            let jitterRange: ClosedRange<Double>? = isManualRefresh ? (0.0...2.0) : nil
            var finalFeed: [IPodVideoItem] = []
            var seenIds = Set<String>()
            var favoriteSection: [IPodVideoItem] = []

            // 1) Favorite channel videos scored by completion/watch history + impression fatigue + diversity
            let channelPool = Array(channelItemsById.values)
            if !channelPool.isEmpty {
                var favScores: [String: Double] = [:]
                for item in channelPool {
                    favScores[item.videoId] = self.recommendationScore(
                        for: item,
                        watchedIds: watchedIds,
                        skippedIds: skippedIds,
                        impressions: impressions,
                        channelSignals: channelSignals,
                        topicWeights: topicWeights,
                        sessionSignals: sessionSnapshot,
                        baseOrderBonus: 2.0,
                        jitterRange: jitterRange
                    )
                }
                favoriteSection = self.diversifyAndSelect(
                    candidates: channelPool,
                    scoredById: favScores,
                    limit: self.favoriteFeedLimit,
                    maxConsecutiveSameChannel: 1,
                    maxPerChannel: 3
                )
                for item in favoriteSection {
                    seenIds.insert(item.videoId)
                }
                finalFeed.append(contentsOf: favoriteSection)
            }

            var favChannelIds = Set(favoriteChannels.compactMap { $0.channelId }.filter { !$0.isEmpty })
            var favChannelNames = Set(favoriteChannels.map { $0.channelName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty && $0 != "youtube" })
            for favItem in favoriteSection {
                if let cid = favItem.channelId, !cid.isEmpty {
                    favChannelIds.insert(cid)
                }
                let cname = favItem.channelName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if !cname.isEmpty && cname != "youtube" {
                    favChannelNames.insert(cname)
                }
            }

            func isFromFavoriteChannel(_ item: IPodVideoItem) -> Bool {
                if let cid = item.channelId, !cid.isEmpty, favChannelIds.contains(cid) {
                    return true
                }
                let cname = item.channelName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return !cname.isEmpty && cname != "youtube" && favChannelNames.contains(cname)
            }

            // 2) Related + Search-seed + Discovery ranked uniformly with diversity & impression fatigue
            let relatedTarget = favoriteSection.isEmpty ? self.feedTargetCount : self.relatedFeedLimit
            var candidateMap: [String: IPodVideoItem] = [:]
            var originBonus: [String: Double] = [:]

            for item in priorityItems where !seenIds.contains(item.videoId) && !isFromFavoriteChannel(item) {
                if candidateMap[item.videoId] == nil {
                    candidateMap[item.videoId] = item
                    originBonus[item.videoId] = 1.4
                }
            }
            for item in searchDiscoveryItems where !seenIds.contains(item.videoId) {
                if candidateMap[item.videoId] == nil {
                    candidateMap[item.videoId] = item
                    originBonus[item.videoId] = isFromFavoriteChannel(item) ? 0.2 : 1.1
                }
            }
            for item in generalDiscoveryItems where !seenIds.contains(item.videoId) {
                if candidateMap[item.videoId] == nil {
                    candidateMap[item.videoId] = item
                    originBonus[item.videoId] = isFromFavoriteChannel(item) ? -0.4 : 0.3
                }
            }
            // Fallback pool including related items from favorite channels only if other channels are sparse
            for item in priorityItems where !seenIds.contains(item.videoId) {
                if candidateMap[item.videoId] == nil {
                    candidateMap[item.videoId] = item
                    originBonus[item.videoId] = 0.0
                }
            }

            let relatedPool = Array(candidateMap.values)
            var relatedScores: [String: Double] = [:]
            for item in relatedPool {
                relatedScores[item.videoId] = self.recommendationScore(
                    for: item,
                    watchedIds: watchedIds,
                    skippedIds: skippedIds,
                    impressions: impressions,
                    channelSignals: channelSignals,
                    topicWeights: topicWeights,
                    sessionSignals: sessionSnapshot,
                    baseOrderBonus: originBonus[item.videoId] ?? 0,
                    jitterRange: jitterRange
                )
            }

            let relatedSection = self.diversifyAndSelect(
                candidates: relatedPool,
                scoredById: relatedScores,
                limit: relatedTarget,
                maxConsecutiveSameChannel: 1,
                maxPerChannel: 2
            )
            finalFeed.append(contentsOf: relatedSection)

            DispatchQueue.main.async {
                guard activeGen == self.fetchGeneration else {
                    completion(!self.homeFeedVideos.isEmpty)
                    return
                }
                self.isFetchingVideos = false
                if !finalFeed.isEmpty {
                    self.homeFeedVideos = finalFeed
                    self.signalLock.lock()
                    self.impressionRecordedForCurrentSnapshot = false
                    self.signalLock.unlock()
                }
                self.lastFetchWasNetworkError = finalFeed.isEmpty && !anyHTTP200
                self.loadArtworksAsync(for: self.homeFeedVideos)
                completion(!self.homeFeedVideos.isEmpty)
            }
        }
    }

    func buildRelatedQueue(startingWith chosen: IPodTrack) -> [IPodTrack] {
        let base = displayTracks
        var result: [IPodTrack] = [chosen]
        var seen = Set<String>([chosen.id])
        for item in base where !seen.contains(item.id) {
            seen.insert(item.id)
            result.append(item)
        }
        return result
    }

    func ensureVideoTrackInCatalog(_ track: IPodTrack, preferredIndex: Int) -> Int {
        let vid = Self.videoId(fromTrackId: track.id)
        guard !vid.isEmpty else { return 0 }

        var activeList = isSearchingCatalog ? searchResults : homeFeedVideos
        if let existingIdx = activeList.firstIndex(where: { $0.videoId == vid }) {
            if let art = track.artworkImage {
                cacheLock.lock()
                if artworkByVideoId[vid] == nil {
                    artworkByVideoId[vid] = art
                }
                cacheLock.unlock()
            }
            if cachedArtwork(for: vid) == nil {
                ensureArtworkLoaded(for: track)
            }
            return existingIdx
        }

        cacheLock.lock()
        let cachedMeta = cachedVideoItemsById[vid]
        cacheLock.unlock()

        let insertedItem = cachedMeta ?? IPodVideoItem(
            videoId: vid,
            title: track.title,
            channelName: track.artist,
            channelId: nil,
            duration: track.duration,
            thumbnailURL: "https://i.ytimg.com/vi/\(vid)/hqdefault.jpg",
            publishedTimeText: nil
        )
        let maxCap = isSearchingCatalog ? max(activeList.count + 1, 40) : feedTargetCount
        let clampedTarget = activeList.count >= maxCap ? max(0, maxCap - 1) : activeList.count
        let insertIdx = min(max(0, preferredIndex), clampedTarget)
        activeList.insert(insertedItem, at: insertIdx)
        if activeList.count > maxCap {
            activeList.removeLast()
        }
        if isSearchingCatalog {
            searchResults = activeList
        } else {
            homeFeedVideos = activeList
        }

        if let art = track.artworkImage {
            cacheLock.lock()
            if artworkByVideoId[vid] == nil {
                artworkByVideoId[vid] = art
            }
            cacheLock.unlock()
        }
        if cachedArtwork(for: vid) == nil {
            loadArtworksAsync(for: [insertedItem])
        }
        return insertIdx
    }

    func fetchRelatedRecommendations(
        for seedTrack: IPodTrack,
        excludeVideoIds: Set<String>,
        limit: Int = 25,
        completion: @escaping ([IPodTrack]) -> Void
    ) {
        let vid = Self.videoId(fromTrackId: seedTrack.id)
        guard !vid.isEmpty else {
            DispatchQueue.main.async { completion([]) }
            return
        }
        let dismissed = Set(loadDismissedVideoIds())
        let suppressed = loadSuppressedChannels()

        signalLock.lock()
        let watched = Set(loadWatchedVideoIds())
        let skippedIds = Set(loadSkippedVideoIdsUnlocked())
        let impressions = loadImpressionStatsUnlocked()
        let channelSignals = loadChannelSignalsUnlocked()
        let recentSearches = loadRecentSearchQueriesUnlocked()
        let historySnapshot = loadWatchHistoryUnlocked()
        let sessionSnapshot = sessionSignals
        signalLock.unlock()

        let topicWeights = buildTopicWeightProfileUnlocked(
            history: historySnapshot,
            searches: recentSearches,
            session: sessionSnapshot
        )

        fetchRelatedVideosRaw(videoId: vid) { [weak self] items, _ in
            guard let self = self else { return }
            let eligible = items.filter { item in
                item.videoId != vid
                    && !excludeVideoIds.contains(item.videoId)
                    && !dismissed.contains(item.videoId)
                    && !self.matchesSuppressedChannel(channelId: item.channelId, channelName: item.channelName, suppressed: suppressed)
            }
            var scores: [String: Double] = [:]
            for (idx, item) in eligible.enumerated() {
                // Keep mild relevance bias toward top YouTube Up Next items while blending session & affinity signals.
                let positionPrior = max(0.0, 2.2 - Double(idx) * 0.12)
                scores[item.videoId] = self.recommendationScore(
                    for: item,
                    watchedIds: watched,
                    skippedIds: skippedIds,
                    impressions: impressions,
                    channelSignals: channelSignals,
                    topicWeights: topicWeights,
                    sessionSignals: sessionSnapshot,
                    baseOrderBonus: positionPrior,
                    jitterRange: nil
                )
            }
            let chosen = self.diversifyAndSelect(
                candidates: eligible,
                scoredById: scores,
                limit: limit,
                maxConsecutiveSameChannel: 1,
                maxPerChannel: 2
            )
            self.loadArtworksAsync(for: chosen)
            let tracks = chosen.map { self.makeTrack(from: $0) }
            DispatchQueue.main.async {
                completion(tracks)
            }
        }
    }

    // MARK: - YouTube Video Search & Related Parsing (No Login, Ad-Free)
    func searchVideos(query: String, completion: @escaping (Bool) -> Void) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            completion(false)
            return
        }

        recordVideoSearchQuery(trimmed)
        isSearchingCatalog = true
        isFetchingVideos = true
        lastFetchWasNetworkError = false
        fetchGeneration += 1
        let activeGen = fetchGeneration

        performSearchRequest(query: trimmed) { [weak self] items, ok200 in
            guard let self = self else { return }
            DispatchQueue.main.async {
                guard activeGen == self.fetchGeneration else {
                    completion(!self.searchResults.isEmpty)
                    return
                }
                self.isFetchingVideos = false
                self.searchResults = items
                self.lastFetchWasNetworkError = items.isEmpty && !ok200
                self.loadArtworksAsync(for: items)
                completion(!items.isEmpty)
            }
        }
    }

    private func performSearchRequest(query: String, completion: @escaping ([IPodVideoItem], Bool) -> Void) {
        guard let endpoint = URL(string: "https://www.youtube.com/youtubei/v1/search?prettyPrint=false") else {
            completion([], false)
            return
        }
        let payload: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "WEB",
                    "clientVersion": "2.20250312.04.00",
                    "hl": "id",
                    "gl": "ID"
                ]
            ],
            "query": query
        ]

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 11.0
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/133.0.0.0 Safari/537.36",
            forHTTPHeaderField: "User-Agent"
        )
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        session.dataTask(with: request) { [weak self] data, response, error in
            guard let self = self else {
                completion([], false)
                return
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard error == nil, status == 200, let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) else {
                completion([], status == 200)
                return
            }
            let parsed = self.parseVideoItems(from: json)
            completion(parsed, true)
        }.resume()
    }

    private func fetchRelatedVideosRaw(videoId: String, completion: @escaping ([IPodVideoItem], Bool) -> Void) {
        guard let endpoint = URL(string: "https://www.youtube.com/youtubei/v1/next?prettyPrint=false") else {
            completion([], false)
            return
        }
        let payload: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "WEB",
                    "clientVersion": "2.20250312.04.00",
                    "hl": "id",
                    "gl": "ID"
                ]
            ],
            "videoId": videoId
        ]

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 11.0
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/133.0.0.0 Safari/537.36",
            forHTTPHeaderField: "User-Agent"
        )
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        session.dataTask(with: request) { [weak self] data, response, error in
            guard let self = self else {
                completion([], false)
                return
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard error == nil, status == 200, let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) else {
                completion([], status == 200)
                return
            }
            let parsed = self.parseVideoItems(from: json)
            completion(parsed, true)
        }.resume()
    }

    private func fetchChannelLatestVideos(
        channel: FavoriteChannelSeed,
        completion: @escaping ([IPodVideoItem], Bool) -> Void
    ) {
        if let cid = channel.channelId, cid.hasPrefix("UC"),
           let endpoint = URL(string: "https://www.youtube.com/youtubei/v1/browse?prettyPrint=false") {
            let payload: [String: Any] = [
                "context": [
                    "client": [
                        "clientName": "WEB",
                        "clientVersion": "2.20250312.04.00",
                        "hl": "id",
                        "gl": "ID"
                    ]
                ],
                "browseId": cid,
                "params": "EgZ2aWRlb3PyBgQKAjoA"
            ]
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.timeoutInterval = 10.0
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(
                "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/133.0.0.0 Safari/537.36",
                forHTTPHeaderField: "User-Agent"
            )
            request.httpBody = try? JSONSerialization.data(withJSONObject: payload)

            session.dataTask(with: request) { [weak self] data, response, error in
                guard let self = self else {
                    completion([], false)
                    return
                }
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if error == nil, status == 200, let data = data,
                   let json = try? JSONSerialization.jsonObject(with: data) {
                    let browseTitle = self.extractChannelTitleFromBrowseJSON(json)
                    let safeChannelName: String?
                    if let title = browseTitle, !self.isMetricsOrDateText(title) {
                        safeChannelName = title
                        self.healWatchHistoryChannelName(channelId: cid, cleanName: title)
                    } else if !self.isMetricsOrDateText(channel.channelName) {
                        safeChannelName = channel.channelName
                    } else {
                        safeChannelName = nil
                    }
                    let parsed = self.parseVideoItems(
                        from: json,
                        defaultChannelName: safeChannelName,
                        defaultChannelId: cid
                    )
                    if !parsed.isEmpty {
                        completion(parsed, true)
                        return
                    }
                }
                guard !self.isMetricsOrDateText(channel.channelName),
                      channel.channelName.lowercased() != "youtube" else {
                    completion([], status == 200)
                    return
                }
                self.performSearchRequest(query: channel.channelName) { items, ok200 in
                    let targetLower = channel.channelName.lowercased()
                    let filtered = items.filter { $0.channelName.lowercased() == targetLower }
                    completion(filtered.isEmpty ? items : filtered, ok200)
                }
            }.resume()
            return
        }

        guard !isMetricsOrDateText(channel.channelName),
              channel.channelName.lowercased() != "youtube" else {
            completion([], false)
            return
        }
        performSearchRequest(query: channel.channelName) { items, ok200 in
            let targetLower = channel.channelName.lowercased()
            let filtered = items.filter { $0.channelName.lowercased() == targetLower }
            completion(filtered.isEmpty ? items : filtered, ok200)
        }
    }

    private func extractChannelTitleFromBrowseJSON(_ json: Any) -> String? {
        guard let root = json as? [String: Any] else { return nil }
        if let meta = root["metadata"] as? [String: Any],
           let cmr = meta["channelMetadataRenderer"] as? [String: Any],
           let title = (cmr["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !title.isEmpty {
            return title
        }
        if let header = root["header"] as? [String: Any],
           let phr = header["pageHeaderRenderer"] as? [String: Any],
           let title = (phr["pageTitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !title.isEmpty {
            return title
        }
        return nil
    }

    private func healWatchHistoryChannelName(channelId: String, cleanName: String) {
        guard !channelId.isEmpty, !cleanName.isEmpty else { return }
        signalLock.lock()
        defer { signalLock.unlock() }
        var history = loadWatchHistoryUnlocked()
        var changed = false
        for i in history.indices where history[i].channelId == channelId {
            if isMetricsOrDateText(history[i].channelName) || history[i].channelName.lowercased() == "youtube" {
                history[i].channelName = cleanName
                changed = true
            }
        }
        if changed {
            saveWatchHistoryUnlocked(history)
        }
    }

    private func parseVideoItems(
        from root: Any,
        defaultChannelName: String? = nil,
        defaultChannelId: String? = nil
    ) -> [IPodVideoItem] {
        var results: [IPodVideoItem] = []
        var seenIds = Set<String>()

        func traverse(_ node: Any) {
            if let dict = node as? [String: Any] {
                if let vr = dict["videoRenderer"] as? [String: Any],
                   let parsed = parseVideoRenderer(vr, defaultChannelName: defaultChannelName, defaultChannelId: defaultChannelId),
                   !seenIds.contains(parsed.videoId) {
                    seenIds.insert(parsed.videoId)
                    results.append(parsed)
                }
                if let cvr = dict["compactVideoRenderer"] as? [String: Any],
                   let parsed = parseVideoRenderer(cvr, defaultChannelName: defaultChannelName, defaultChannelId: defaultChannelId),
                   !seenIds.contains(parsed.videoId) {
                    seenIds.insert(parsed.videoId)
                    results.append(parsed)
                }
                if let lvm = dict["lockupViewModel"] as? [String: Any],
                   let parsed = parseLockupViewModel(lvm, defaultChannelName: defaultChannelName, defaultChannelId: defaultChannelId),
                   !seenIds.contains(parsed.videoId) {
                    seenIds.insert(parsed.videoId)
                    results.append(parsed)
                }
                for value in dict.values {
                    traverse(value)
                }
            } else if let arr = node as? [Any] {
                for element in arr {
                    traverse(element)
                }
            }
        }

        traverse(root)
        return Array(results.prefix(40))
    }

    private func parseVideoRenderer(
        _ vr: [String: Any],
        defaultChannelName: String? = nil,
        defaultChannelId: String? = nil
    ) -> IPodVideoItem? {
        guard let vid = vr["videoId"] as? String, !vid.isEmpty else { return nil }
        if vr["upcomingEventData"] != nil { return nil }

        let title = extractText(from: vr["title"])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !title.isEmpty else { return nil }

        let rawChannelCandidates = [
            extractText(from: vr["ownerText"]),
            extractText(from: vr["shortBylineText"]),
            extractText(from: vr["longBylineText"])
        ].compactMap { $0 }
        let channel = pickCleanChannelName(from: rawChannelCandidates, fallback: defaultChannelName ?? "YouTube")
        let extractedChannelId = extractBrowseId(from: vr["ownerText"])
            ?? extractBrowseId(from: vr["shortBylineText"])
            ?? extractBrowseId(from: vr["longBylineText"])
            ?? extractBrowseId(from: vr["channelThumbnailSupportedRenderers"])
            ?? defaultChannelId

        let lengthStr = extractText(from: vr["lengthText"]) ?? ""
        let duration = parseDurationText(lengthStr)
        let badgesText = extractAllBadgeText(from: vr).lowercased()
        let isLive = badgesText.contains("live")
        if duration <= 0 && !isLive {
            return nil
        }

        let publishedBadge = isLive ? nil : extractText(from: vr["publishedTimeText"]).flatMap { formatCompactPublishedText($0) }
        let thumbURL = pickThumbnailURL(from: vr["thumbnail"]) ?? "https://i.ytimg.com/vi/\(vid)/hqdefault.jpg"
        return IPodVideoItem(
            videoId: vid,
            title: title,
            channelName: channel.isEmpty ? "YouTube" : channel,
            channelId: extractedChannelId,
            duration: duration,
            thumbnailURL: thumbURL,
            publishedTimeText: publishedBadge
        )
    }

    private func parseLockupViewModel(
        _ lvm: [String: Any],
        defaultChannelName: String? = nil,
        defaultChannelId: String? = nil
    ) -> IPodVideoItem? {
        guard let vid = lvm["contentId"] as? String, vid.count == 11 else { return nil }
        guard let metaWrapper = lvm["metadata"] as? [String: Any],
              let lockupMeta = metaWrapper["lockupMetadataViewModel"] as? [String: Any],
              let titleObj = lockupMeta["title"] as? [String: Any],
              let title = (titleObj["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else {
            return nil
        }

        var bylineCandidates: [String] = []
        var rowTexts: [String] = []
        if let metaInner = lockupMeta["metadata"] as? [String: Any],
           let cmvm = metaInner["contentMetadataViewModel"] as? [String: Any],
           let rows = cmvm["metadataRows"] as? [[String: Any]] {
            for row in rows {
                let rowExt = row["lockupContentMetadataRowExtension"] as? [String: Any]
                let isBylineRow = (rowExt?["contentType"] as? String) == "METADATA_ROW_CONTENT_TYPE_BYLINE"
                if let parts = row["metadataParts"] as? [[String: Any]] {
                    for part in parts {
                        if let textObj = part["text"] as? [String: Any],
                           let content = (textObj["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !content.isEmpty {
                            rowTexts.append(content)
                            let hasChannelRun: Bool = {
                                guard let runs = textObj["commandRuns"] as? [[String: Any]] else { return false }
                                return runs.contains { run in
                                    let str = "\(run)"
                                    return str.contains("WEB_PAGE_TYPE_CHANNEL") || str.contains("/@")
                                }
                            }()
                            if isBylineRow || hasChannelRun {
                                bylineCandidates.append(content)
                            }
                        }
                    }
                }
            }
        }
        var avatarChannelCandidate: String? = nil
        if let img = lockupMeta["image"] as? [String: Any],
           let davm = img["decoratedAvatarViewModel"] as? [String: Any],
           let a11y = (davm["a11yLabel"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !a11y.isEmpty {
            let cleaned = stripChannelA11yPrefix(a11y)
            if !cleaned.isEmpty {
                avatarChannelCandidate = cleaned
            }
        }
        let cleanDefault = defaultChannelName.flatMap { isMetricsOrDateText($0) ? nil : $0 }
        let cleanAvatar = avatarChannelCandidate.flatMap { isMetricsOrDateText($0) ? nil : $0 }
        let fallbackChan = cleanDefault ?? cleanAvatar ?? "YouTube"
        var channelCandidates = bylineCandidates
        if let av = cleanAvatar {
            channelCandidates.append(av)
        }
        channelCandidates.append(contentsOf: rowTexts)
        let channelName = pickCleanChannelName(from: channelCandidates, fallback: fallbackChan)
        let extractedChannelId = extractBrowseId(from: lockupMeta) ?? defaultChannelId

        var duration: TimeInterval = 0
        var isLive = false
        var thumbURL = "https://i.ytimg.com/vi/\(vid)/hqdefault.jpg"

        if let contentImage = lvm["contentImage"] as? [String: Any],
           let thumbVM = contentImage["thumbnailViewModel"] as? [String: Any] {
            if let imageDict = thumbVM["image"] as? [String: Any],
               let sources = imageDict["sources"] as? [[String: Any]] {
                if let pref = sources.first(where: {
                    let w = $0["width"] as? Int ?? 0
                    return w >= 320 && w <= 640
                }), let urlStr = pref["url"] as? String, !urlStr.isEmpty {
                    thumbURL = normalizeURLString(urlStr)
                } else if let last = sources.last, let urlStr = last["url"] as? String, !urlStr.isEmpty {
                    thumbURL = normalizeURLString(urlStr)
                }
            }
            if let overlays = thumbVM["overlays"] as? [[String: Any]] {
                for ov in overlays {
                    if let bottom = ov["thumbnailBottomOverlayViewModel"] as? [String: Any],
                       let badges = bottom["badges"] as? [[String: Any]] {
                        for b in badges {
                            if let bvm = b["thumbnailBadgeViewModel"] as? [String: Any],
                               let txt = bvm["text"] as? String {
                                let lower = txt.lowercased()
                                if lower.contains("live") {
                                    isLive = true
                                } else {
                                    let parsedDur = parseDurationText(txt)
                                    if parsedDur > 0 { duration = parsedDur }
                                }
                            }
                        }
                    }
                }
            }
        }

        if duration <= 0 && !isLive {
            return nil
        }

        let publishedBadge: String? = isLive ? nil : rowTexts.compactMap { formatCompactPublishedTextIfRelativeTime($0) }.first
        return IPodVideoItem(
            videoId: vid,
            title: title,
            channelName: channelName,
            channelId: extractedChannelId,
            duration: duration,
            thumbnailURL: thumbURL,
            publishedTimeText: publishedBadge
        )
    }

    private func stripChannelA11yPrefix(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixes = ["Buka channel ", "Buka saluran ", "Go to channel ", "Ke channel "]
        for p in prefixes where text.lowercased().hasPrefix(p.lowercased()) {
            text = String(text.dropFirst(p.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        return text
    }

    private func isMetricsOrDateText(_ raw: String) -> Bool {
        let normalized = raw
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{202F}", with: " ")
            .replacingOccurrences(of: "\u{2009}", with: " ")
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.isEmpty { return true }
        let lower = normalized.lowercased()
        let bannedTokens = [
            "ditonton", "x ditonton", "kali ditonton", "penayangan", "tayangan",
            "tidak ada penayangan", "no views", "views", "view", "menonton", "watching",
            "subscriber", "pelanggan", "yang lalu", "lalu", "ago", "streamed",
            "disiarkan", "premiered", "tayang perdana", "dijadwalkan"
        ]
        if bannedTokens.contains(where: { lower.contains($0) }) {
            return true
        }
        // Compact view counts such as "1,7 jt", "450 rb", "1,2 ribu", "12K", "3.4M", or pure integers
        if normalized.range(of: #"^\d+([.,]\d+)?\s*(rb|ribu|jt|juta|m|k|b|miliar)?(\s*x)?$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return true
        }
        return false
    }

    private func pickCleanChannelName(from candidates: [String], fallback: String) -> String {
        for raw in candidates {
            let parts = raw
                .replacingOccurrences(of: "\u{00A0}", with: " ")
                .replacingOccurrences(of: "\u{202F}", with: " ")
                .components(separatedBy: "•")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            for part in parts where !isMetricsOrDateText(part) {
                return part
            }
        }
        let cleanFallback = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanFallback.isEmpty && !isMetricsOrDateText(cleanFallback) {
            return cleanFallback
        }
        return "YouTube"
    }

    private func formatCompactPublishedTextIfRelativeTime(_ raw: String) -> String? {
        let lower = raw.lowercased()
        let timeTokens = [
            "lalu", "ago", "kemarin", "yesterday", "detik", "menit", "mnt",
            "jam", "hari", "minggu", "mgg", "bulan", "bln", "tahun", "thn",
            "second", "minute", "hour", "day", "week", "month", "year"
        ]
        guard timeTokens.contains(where: { lower.contains($0) }) else { return nil }
        return formatCompactPublishedText(raw)
    }

    private func formatCompactPublishedText(_ raw: String) -> String? {
        var s = raw.replacingOccurrences(of: "\u{00A0}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        let stripPrefixes = ["Streamed ", "Disiarkan ", "Premiered ", "Tayang perdana "]
        for p in stripPrefixes where s.lowercased().hasPrefix(p.lowercased()) {
            s = String(s.dropFirst(p.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        s = s.replacingOccurrences(of: " yang lalu", with: " lalu", options: .caseInsensitive)
        s = s.replacingOccurrences(of: " menit", with: " mnt", options: .caseInsensitive)
        s = s.replacingOccurrences(of: " detik", with: " dtk", options: .caseInsensitive)
        s = s.replacingOccurrences(of: " minggu", with: " mgg", options: .caseInsensitive)
        s = s.replacingOccurrences(of: " bulan", with: " bln", options: .caseInsensitive)
        s = s.replacingOccurrences(of: " tahun", with: " thn", options: .caseInsensitive)
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    private func extractBrowseId(from anyValue: Any?) -> String? {
        guard let anyValue = anyValue else { return nil }
        if let dict = anyValue as? [String: Any] {
            if let bid = dict["browseId"] as? String, bid.hasPrefix("UC") {
                return bid
            }
            for v in dict.values {
                if let found = extractBrowseId(from: v) {
                    return found
                }
            }
        } else if let arr = anyValue as? [Any] {
            for item in arr {
                if let found = extractBrowseId(from: item) {
                    return found
                }
            }
        }
        return nil
    }

    private func extractAllBadgeText(from vr: [String: Any]) -> String {
        var parts: [String] = []
        if let overlays = vr["thumbnailOverlays"] as? [[String: Any]] {
            for ov in overlays {
                if let badge = ov["thumbnailOverlayTimeStatusRenderer"] as? [String: Any] {
                    if let style = badge["style"] as? String { parts.append(style) }
                    if let txt = extractText(from: badge["text"]) { parts.append(txt) }
                }
            }
        }
        if let badges = vr["badges"] as? [[String: Any]] {
            for b in badges {
                if let renderer = b["metadataBadgeRenderer"] as? [String: Any] {
                    if let label = renderer["label"] as? String { parts.append(label) }
                    if let style = renderer["style"] as? String { parts.append(style) }
                }
            }
        }
        return parts.joined(separator: " ")
    }

    private func pickThumbnailURL(from anyThumb: Any?) -> String? {
        guard let dict = anyThumb as? [String: Any],
              let thumbs = dict["thumbnails"] as? [[String: Any]] else {
            return nil
        }
        if let pref = thumbs.first(where: {
            let w = $0["width"] as? Int ?? 0
            return w >= 320 && w <= 640
        }), let str = pref["url"] as? String, !str.isEmpty {
            return normalizeURLString(str)
        }
        if let last = thumbs.last, let str = last["url"] as? String, !str.isEmpty {
            return normalizeURLString(str)
        }
        return nil
    }

    private func normalizeURLString(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("//") ? ("https:" + trimmed) : trimmed
    }

    private func extractText(from anyValue: Any?) -> String? {
        guard let dict = anyValue as? [String: Any] else { return nil }
        if let simple = dict["simpleText"] as? String {
            return simple
        }
        if let runs = dict["runs"] as? [[String: Any]] {
            let joined = runs.compactMap { $0["text"] as? String }.joined()
            if !joined.isEmpty { return joined }
        }
        return nil
    }

    private func parseDurationText(_ raw: String) -> TimeInterval {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let sep: Character = cleaned.contains(":") ? ":" : "."
        let parts = cleaned.split(separator: sep).compactMap { Double($0) }
        guard parts.count >= 2 else { return 0 }
        var total: Double = 0
        for p in parts {
            total = total * 60.0 + p
        }
        return total
    }

    // MARK: - Stream Resolution [Anti-59s Full-Length Video + HLS]
    private enum VideoClientKind {
        case ios
        case visionOS
        case androidVR
        case android

        var clientName: String {
            switch self {
            case .ios:       return "IOS"
            case .visionOS:  return "VISIONOS"
            case .androidVR: return "ANDROID_VR"
            case .android:   return "ANDROID"
            }
        }

        var clientId: String {
            switch self {
            case .ios:       return "5"
            case .visionOS:  return "101"
            case .androidVR: return "28"
            case .android:   return "3"
            }
        }

        var clientVersion: String {
            switch self {
            case .ios:       return "20.10.4"
            case .visionOS:  return "1.02"
            case .androidVR: return "1.65.10"
            case .android:   return "20.14.43"
            }
        }

        var userAgent: String {
            switch self {
            case .ios:
                return "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)"
            case .visionOS:
                return "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
            case .androidVR:
                return "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip"
            case .android:
                return "com.google.android.youtube/20.14.43 (Linux; U; Android 14) gzip"
            }
        }

        func context(visitorData: String?) -> [String: Any] {
            var dict: [String: Any]
            switch self {
            case .ios:
                dict = [
                    "clientName": clientName,
                    "clientVersion": clientVersion,
                    "deviceMake": "Apple",
                    "deviceModel": "iPhone16,2",
                    "osName": "iPhone",
                    "osVersion": "18.3.2.22D82",
                    "hl": "id",
                    "gl": "ID"
                ]
            case .visionOS:
                dict = [
                    "clientName": clientName,
                    "clientVersion": clientVersion,
                    "deviceMake": "Apple",
                    "deviceModel": "RealityDevice17,1",
                    "osName": "visionOS",
                    "osVersion": "26.5.23O471",
                    "hl": "id",
                    "gl": "ID"
                ]
            case .androidVR:
                dict = [
                    "clientName": clientName,
                    "clientVersion": clientVersion,
                    "deviceMake": "Oculus",
                    "deviceModel": "Quest 3",
                    "androidSdkVersion": 32,
                    "osName": "Android",
                    "osVersion": "12L",
                    "hl": "id",
                    "gl": "ID"
                ]
            case .android:
                dict = [
                    "clientName": clientName,
                    "clientVersion": clientVersion,
                    "androidSdkVersion": 34,
                    "osName": "Android",
                    "osVersion": "14",
                    "hl": "id",
                    "gl": "ID"
                ]
            }
            if let vd = visitorData, !vd.isEmpty {
                dict["visitorData"] = vd
            }
            return dict
        }
    }

    private struct VideoAttempt {
        let client: VideoClientKind
        let refreshAndroidVisitorData: Bool
        let omitVisitorData: Bool
    }

    func resolvePlayableVideo(
        for track: IPodTrack,
        forceRefresh: Bool = false,
        preferAlternateClient: Bool = false,
        completion: @escaping (IPodVideoResolutionResult) -> Void
    ) {
        let vid = Self.videoId(fromTrackId: track.id)
        guard !vid.isEmpty else {
            DispatchQueue.main.async {
                completion(.failed(reason: "Invalid Video ID"))
            }
            return
        }

        if !forceRefresh && !preferAlternateClient, let cached = cachedResolvedStream(for: track) {
            DispatchQueue.main.async {
                completion(.playable(cached))
            }
            return
        }

        let attempts: [VideoAttempt] = preferAlternateClient ? [
            VideoAttempt(client: .androidVR, refreshAndroidVisitorData: true, omitVisitorData: false),
            VideoAttempt(client: .androidVR, refreshAndroidVisitorData: true, omitVisitorData: false),
            VideoAttempt(client: .android, refreshAndroidVisitorData: true, omitVisitorData: false),
            VideoAttempt(client: .visionOS, refreshAndroidVisitorData: true, omitVisitorData: false),
            VideoAttempt(client: .ios, refreshAndroidVisitorData: false, omitVisitorData: true)
        ] : [
            VideoAttempt(client: .ios, refreshAndroidVisitorData: false, omitVisitorData: true),
            VideoAttempt(client: .visionOS, refreshAndroidVisitorData: true, omitVisitorData: false),
            VideoAttempt(client: .androidVR, refreshAndroidVisitorData: true, omitVisitorData: false),
            VideoAttempt(client: .androidVR, refreshAndroidVisitorData: true, omitVisitorData: false),
            VideoAttempt(client: .visionOS, refreshAndroidVisitorData: true, omitVisitorData: false),
            VideoAttempt(client: .android, refreshAndroidVisitorData: true, omitVisitorData: false),
            VideoAttempt(client: .android, refreshAndroidVisitorData: false, omitVisitorData: true)
        ]

        resolveVideoAttempt(
            videoId: vid,
            attempts: attempts,
            index: 0,
            lastErrorReason: "Video unavailable"
        ) { [weak self] result in
            if case .playable(let stream) = result, let self = self {
                self.cacheLock.lock()
                self.resolvedStreamCache[vid] = (stream: stream, resolvedAt: Date())
                self.cacheLock.unlock()
            }
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }

    private func resolveVideoAttempt(
        videoId: String,
        attempts: [VideoAttempt],
        index: Int,
        lastErrorReason: String,
        completion: @escaping (IPodVideoResolutionResult) -> Void
    ) {
        guard attempts.indices.contains(index) else {
            completion(.failed(reason: lastErrorReason))
            return
        }

        let attempt = attempts[index]
        let client = attempt.client
        guard let endpoint = URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false") else {
            completion(.failed(reason: "Invalid player endpoint"))
            return
        }

        func execute(visitorData: String?) {
            let payload: [String: Any] = [
                "context": ["client": client.context(visitorData: visitorData)],
                "videoId": videoId,
                "contentCheckOk": true,
                "racyCheckOk": true
            ]

            var req = URLRequest(url: endpoint)
            req.httpMethod = "POST"
            req.timeoutInterval = 11.0
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
            req.setValue(client.clientId, forHTTPHeaderField: "X-YouTube-Client-Name")
            req.setValue(client.clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
            req.httpBody = try? JSONSerialization.data(withJSONObject: payload)

            session.dataTask(with: req) { [weak self] data, response, error in
                guard let self = self else { return }
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard error == nil, status == 200, let data = data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    let msg = error?.localizedDescription ?? "HTTP \(status) (\(client.clientName))"
                    self.resolveVideoAttempt(
                        videoId: videoId,
                        attempts: attempts,
                        index: index + 1,
                        lastErrorReason: msg,
                        completion: completion
                    )
                    return
                }

                guard let streamingData = json["streamingData"] as? [String: Any] else {
                    let playStatus = json["playabilityStatus"] as? [String: Any]
                    let msg = (playStatus?["reason"] as? String) ?? "Missing streamingData (\(client.clientName))"
                    self.resolveVideoAttempt(
                        videoId: videoId,
                        attempts: attempts,
                        index: index + 1,
                        lastErrorReason: msg,
                        completion: completion
                    )
                    return
                }

                var durationSec: TimeInterval? = nil
                if let details = json["videoDetails"] as? [String: Any],
                   let lenStr = details["lengthSeconds"] as? String,
                   let parsed = Double(lenStr), parsed > 0 {
                    durationSec = parsed
                }

                if let hlsStr = streamingData["hlsManifestUrl"] as? String,
                   !hlsStr.isEmpty,
                   let hlsURL = URL(string: hlsStr) {
                    self.inspectHLSMasterPlaylist(url: hlsURL, userAgent: client.userAgent) { qualities, audioOnlyURL in
                        let defaultPortrait = Self.selectDefaultPortraitQuality(from: qualities)
                        let progressiveFallbacks = self.extractProgressiveCandidates(from: streamingData, client: client)
                        let resolved = IPodResolvedVideoStream(
                            videoId: videoId,
                            url: hlsURL,
                            userAgent: client.userAgent,
                            isHLS: true,
                            audioOnlyURL: audioOnlyURL,
                            audioOnlyUserAgent: audioOnlyURL != nil ? client.userAgent : nil,
                            qualityOptions: qualities,
                            defaultPortraitQuality: defaultPortrait,
                            duration: durationSec,
                            hasFullLengthStream: true,
                            fallbackCandidates: progressiveFallbacks.map { (url: $0.url, userAgent: client.userAgent) }
                        )
                        completion(.playable(resolved))
                    }
                    return
                }

                if client == .ios || client == .visionOS {
                    self.resolveVideoAttempt(
                        videoId: videoId,
                        attempts: attempts,
                        index: index + 1,
                        lastErrorReason: lastErrorReason,
                        completion: completion
                    )
                    return
                }

                let progressive = self.extractProgressiveCandidates(from: streamingData, client: client)
                if let bestPrimary = Self.selectDefaultProgressiveCandidate(from: progressive) {
                    if client == .android, let usedVD = visitorData, !usedVD.isEmpty {
                        self.androidVisitorDataLock.lock()
                        self.androidVisitorData = usedVD
                        self.androidVisitorDataLock.unlock()
                    }
                    let qualities = Self.buildProgressiveQualityOptions(from: progressive, userAgent: client.userAgent)
                    let defaultPortrait = Self.selectDefaultPortraitQuality(from: qualities)
                    let fallbacks: [(url: URL, userAgent: String)] = progressive
                        .filter { $0.url != bestPrimary.url }
                        .map { (url: $0.url, userAgent: client.userAgent) }
                    if durationSec == nil, let ms = bestPrimary.approxDurationMs, ms > 0 {
                        durationSec = ms / 1000.0
                    }
                    let resolved = IPodResolvedVideoStream(
                        videoId: videoId,
                        url: bestPrimary.url,
                        userAgent: client.userAgent,
                        isHLS: false,
                        audioOnlyURL: nil,
                        audioOnlyUserAgent: nil,
                        qualityOptions: qualities,
                        defaultPortraitQuality: defaultPortrait,
                        duration: durationSec,
                        hasFullLengthStream: true,
                        fallbackCandidates: fallbacks
                    )
                    completion(.playable(resolved))
                    return
                }

                if client == .android, let usedVD = visitorData, !usedVD.isEmpty {
                    self.androidVisitorDataLock.lock()
                    if self.androidVisitorData == usedVD {
                        self.androidVisitorData = nil
                    }
                    self.androidVisitorDataLock.unlock()
                }
                self.resolveVideoAttempt(
                    videoId: videoId,
                    attempts: attempts,
                    index: index + 1,
                    lastErrorReason: "Progressive stream unavailable (retrying)",
                    completion: completion
                )
            }.resume()
        }

        switch client {
        case .ios:
            if attempt.omitVisitorData {
                execute(visitorData: nil)
            } else {
                fetchFreshVisitorData(for: .ios) { execute(visitorData: $0) }
            }
        case .visionOS:
            if attempt.omitVisitorData {
                execute(visitorData: nil)
            } else {
                fetchFreshVisitorData(for: .visionOS) { execute(visitorData: $0) }
            }
        case .androidVR:
            if attempt.omitVisitorData {
                execute(visitorData: nil)
            } else {
                fetchFreshVisitorData(for: .androidVR) { execute(visitorData: $0) }
            }
        case .android:
            if attempt.omitVisitorData {
                execute(visitorData: nil)
            } else if attempt.refreshAndroidVisitorData {
                fetchFreshVisitorData(for: .android) { execute(visitorData: $0) }
            } else {
                androidVisitorDataLock.lock()
                let cachedVD = androidVisitorData
                androidVisitorDataLock.unlock()
                if let vd = cachedVD, !vd.isEmpty {
                    execute(visitorData: vd)
                } else {
                    fetchFreshVisitorData(for: .android) { execute(visitorData: $0) }
                }
            }
        }
    }

    private struct ProgressiveCandidate {
        let url: URL
        let height: Int
        let width: Int
        let bitrate: Int
        let label: String
        let approxDurationMs: Double?
    }

    private func extractProgressiveCandidates(from streamingData: [String: Any], client: VideoClientKind) -> [ProgressiveCandidate] {
        let formats = streamingData["formats"] as? [[String: Any]] ?? []
        var items: [ProgressiveCandidate] = []
        var seenURLs = Set<String>()

        for fmt in formats {
            let mime = (fmt["mimeType"] as? String ?? "").lowercased()
            guard mime.contains("video/mp4"),
                  let urlStr = fmt["url"] as? String, !urlStr.isEmpty,
                  !seenURLs.contains(urlStr),
                  let url = URL(string: urlStr) else { continue }
            seenURLs.insert(urlStr)

            let height = (fmt["height"] as? Int) ?? 360
            let width = (fmt["width"] as? Int) ?? 640
            let bitrate = (fmt["bitrate"] as? Int) ?? 0
            let rawLabel = (fmt["qualityLabel"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = (rawLabel?.isEmpty == false) ? rawLabel! : "\(height)p"
            let approxMs = (fmt["approxDurationMs"] as? String).flatMap { Double($0) }

            items.append(ProgressiveCandidate(
                url: url,
                height: height,
                width: width,
                bitrate: bitrate,
                label: label,
                approxDurationMs: approxMs
            ))
        }
        return items.sorted {
            if $0.height != $1.height { return $0.height < $1.height }
            return $0.bitrate < $1.bitrate
        }
    }

    private static func selectDefaultProgressiveCandidate(from candidates: [ProgressiveCandidate]) -> ProgressiveCandidate? {
        if let exact360 = candidates.last(where: { $0.height == 360 }) {
            return exact360
        }
        let underOrEqual360 = candidates.filter { $0.height <= 360 }
        if let bestUnder360 = underOrEqual360.last {
            return bestUnder360
        }
        return candidates.first
    }

    private static func buildProgressiveQualityOptions(from candidates: [ProgressiveCandidate], userAgent: String) -> [IPodVideoQualityOption] {
        var seenHeights = Set<Int>()
        var options: [IPodVideoQualityOption] = []
        for cand in candidates.reversed() {
            guard !seenHeights.contains(cand.height) else { continue }
            seenHeights.insert(cand.height)
            let w = max(cand.width, Int((Double(cand.height) * 16.0 / 9.0).rounded()))
            options.append(IPodVideoQualityOption(
                id: "\(cand.height)p",
                label: "\(cand.height)p",
                height: cand.height,
                maxSize: CGSize(width: w, height: cand.height),
                peakBitRate: 0,
                directURL: cand.url,
                userAgent: userAgent
            ))
        }
        if options.isEmpty {
            options.append(IPodVideoQualityOption(
                id: "360p",
                label: "360p",
                height: 360,
                maxSize: CGSize(width: 640, height: 360),
                peakBitRate: 0,
                directURL: nil,
                userAgent: userAgent
            ))
        }
        return options
    }

    private func inspectHLSMasterPlaylist(
        url: URL,
        userAgent: String,
        completion: @escaping ([IPodVideoQualityOption], URL?) -> Void
    ) {
        var req = URLRequest(url: url)
        req.timeoutInterval = 7.0
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        session.dataTask(with: req) { data, response, error in
            let fallbackQualities = Self.defaultHLSFallbackOptions()
            guard error == nil,
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let data = data,
                  let body = String(data: data, encoding: .utf8) else {
                completion(fallbackQualities, nil)
                return
            }

            struct HLSAudioCandidate {
                let groupId: String
                let uri: URL
                let rawLine: String
                let isOriginal: Bool
                let isDubbed: Bool
            }

            let lines = body.components(separatedBy: .newlines)
            var audioCandidates: [HLSAudioCandidate] = []
            var bestAVCByHeight: [Int: (
                width: Int,
                bandwidth: Double,
                streamInfLine: String,
                variantURI: String,
                audioGroupId: String?
            )] = [:]
            var bestAnyByHeight: [Int: (
                width: Int,
                bandwidth: Double,
                streamInfLine: String,
                variantURI: String,
                audioGroupId: String?
            )] = [:]

            var idx = 0
            while idx < lines.count {
                let trimmed = lines[idx].trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("#EXT-X-MEDIA:") && trimmed.contains("TYPE=AUDIO") {
                    if let uriStr = Self.extractHLSAttribute("URI", from: trimmed),
                       let audioURL = URL(string: uriStr, relativeTo: url)?.absoluteURL {
                        let gid = Self.extractHLSAttribute("GROUP-ID", from: trimmed) ?? ""
                        let fixedLine = trimmed.replacingOccurrences(of: "URI=\"\(uriStr)\"", with: "URI=\"\(audioURL.absoluteString)\"")
                        let trackName = (Self.extractHLSAttribute("NAME", from: trimmed) ?? "").lowercased()
                        let audioContentId = (Self.extractHLSAttribute("YT-EXT-AUDIO-CONTENT-ID", from: trimmed) ?? "").lowercased()
                        let isDub = trackName.contains("dubbed") || trackName.contains("sulih") || audioContentId.hasSuffix(".3")
                        let isOrig = !isDub && (trackName.contains("original") || trackName.contains("asli") || audioContentId.hasSuffix(".4"))
                        audioCandidates.append(HLSAudioCandidate(
                            groupId: gid,
                            uri: audioURL,
                            rawLine: fixedLine,
                            isOriginal: isOrig,
                            isDubbed: isDub
                        ))
                    }
                    idx += 1
                    continue
                }
                if trimmed.hasPrefix("#EXT-X-STREAM-INF:") {
                    var nextIdx = idx + 1
                    var foundURI: String?
                    while nextIdx < lines.count {
                        let candidate = lines[nextIdx].trimmingCharacters(in: .whitespacesAndNewlines)
                        if candidate.isEmpty {
                            nextIdx += 1
                            continue
                        }
                        if !candidate.hasPrefix("#") {
                            foundURI = URL(string: candidate, relativeTo: url)?.absoluteString ?? candidate
                        }
                        break
                    }
                    if let variantURI = foundURI,
                       let resStr = Self.extractHLSRawToken("RESOLUTION", from: trimmed) {
                        let dims = resStr.split(separator: "x").compactMap { Int($0) }
                        if dims.count == 2, dims[1] >= 144 {
                            let width = dims[0]
                            let height = dims[1]
                            let bw = Double(Self.extractHLSRawToken("BANDWIDTH", from: trimmed) ?? "") ?? 0
                            let codecs = (Self.extractHLSAttribute("CODECS", from: trimmed) ?? "").lowercased()
                            let isAVC = codecs.isEmpty || codecs.contains("avc1") || codecs.contains("h264")
                            let audioGroup = Self.extractHLSAttribute("AUDIO", from: trimmed)
                            let cleanInfLine = Self.stripSubtitleAttribute(from: trimmed)

                            if isAVC {
                                if let existing = bestAVCByHeight[height] {
                                    if bw > existing.bandwidth {
                                        bestAVCByHeight[height] = (width, bw, cleanInfLine, variantURI, audioGroup)
                                    }
                                } else {
                                    bestAVCByHeight[height] = (width, bw, cleanInfLine, variantURI, audioGroup)
                                }
                            }
                            if let existing = bestAnyByHeight[height] {
                                if (isAVC && !((Self.extractHLSAttribute("CODECS", from: existing.streamInfLine) ?? "").lowercased().contains("avc1")))
                                    || bw > existing.bandwidth {
                                    bestAnyByHeight[height] = (width, bw, cleanInfLine, variantURI, audioGroup)
                                }
                            } else {
                                bestAnyByHeight[height] = (width, bw, cleanInfLine, variantURI, audioGroup)
                            }
                        }
                    }
                    idx = max(idx + 1, nextIdx)
                    continue
                }
                idx += 1
            }

            let bestVariantByHeight = bestAVCByHeight.isEmpty ? bestAnyByHeight : bestAVCByHeight

            let preferredAudioURL = audioCandidates.sorted {
                if $0.isOriginal != $1.isOriginal { return $0.isOriginal }
                if $0.isDubbed != $1.isDubbed { return !$0.isDubbed }
                let g0 = Int($0.groupId) ?? 0
                let g1 = Int($1.groupId) ?? 0
                return g0 > g1
            }.first?.uri

            func selectOriginalAudioLines(forGroupIds groupIds: Set<String>) -> [String] {
                var result: [String] = []
                for gid in groupIds.sorted() {
                    let groupTracks = audioCandidates.filter { $0.groupId == gid }
                    guard !groupTracks.isEmpty else { continue }
                    let origTracks = groupTracks.filter { $0.isOriginal }
                    let chosenTracks: [HLSAudioCandidate]
                    if !origTracks.isEmpty {
                        chosenTracks = [origTracks[0]]
                    } else {
                        let nonDub = groupTracks.filter { !$0.isDubbed }
                        chosenTracks = nonDub.isEmpty ? [groupTracks[0]] : [nonDub[0]]
                    }
                    for (idx, item) in chosenTracks.enumerated() {
                        result.append(Self.forceAudioMediaDefault(item.rawLine, isDefault: idx == 0))
                    }
                }
                return result
            }

            let sortedHeights = bestVariantByHeight.keys.filter { $0 <= 1080 }.sorted(by: >)
            let heightsToUse = sortedHeights.isEmpty ? bestVariantByHeight.keys.sorted(by: >) : sortedHeights

            var autoURL: URL = url
            var autoManifestBody: String? = nil
            if !heightsToUse.isEmpty {
                var autoLines = ["#EXTM3U", "#EXT-X-INDEPENDENT-SEGMENTS"]
                let usedGroups = Set(heightsToUse.compactMap { bestVariantByHeight[$0]?.audioGroupId }.filter { !$0.isEmpty })
                autoLines.append(contentsOf: selectOriginalAudioLines(forGroupIds: usedGroups))
                for h in heightsToUse {
                    if let info = bestVariantByHeight[h] {
                        autoLines.append(info.streamInfLine)
                        autoLines.append(info.variantURI)
                    }
                }
                let joined = autoLines.joined(separator: "\n") + "\n"
                autoManifestBody = joined
                if let registered = IPodLocalHLSServer.shared.registerManifest(joined) {
                    autoURL = registered
                }
            }

            var options: [IPodVideoQualityOption] = [
                IPodVideoQualityOption(
                    id: "auto",
                    label: "Auto",
                    height: 0,
                    maxSize: .zero,
                    peakBitRate: 0,
                    directURL: autoURL,
                    userAgent: userAgent,
                    hlsManifestBody: autoManifestBody
                )
            ]

            for h in heightsToUse {
                if let info = bestVariantByHeight[h] {
                    var manifestLines = ["#EXTM3U", "#EXT-X-INDEPENDENT-SEGMENTS"]
                    if let gid = info.audioGroupId, !gid.isEmpty {
                        manifestLines.append(contentsOf: selectOriginalAudioLines(forGroupIds: [gid]))
                    }
                    manifestLines.append(info.streamInfLine)
                    manifestLines.append(info.variantURI)
                    let manifestBody = manifestLines.joined(separator: "\n") + "\n"
                    let localURL = IPodLocalHLSServer.shared.registerManifest(manifestBody)

                    options.append(IPodVideoQualityOption(
                        id: "\(h)p",
                        label: "\(h)p",
                        height: h,
                        maxSize: CGSize(width: info.width, height: h),
                        peakBitRate: 0,
                        directURL: localURL,
                        userAgent: userAgent,
                        hlsManifestBody: manifestBody
                    ))
                }
            }

            if options.count <= 1 {
                completion(fallbackQualities, preferredAudioURL)
            } else {
                completion(options, preferredAudioURL)
            }
        }.resume()
    }

    private static func stripSubtitleAttribute(from streamInfLine: String) -> String {
        var s = streamInfLine
        s = s.replacingOccurrences(of: #",\s*SUBTITLES="[^"]*""#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"SUBTITLES="[^"]*"\s*,"#, with: "", options: .regularExpression)
        return s
    }

    private static func forceAudioMediaDefault(_ line: String, isDefault: Bool) -> String {
        var s = line
        let targetDefault = isDefault ? "DEFAULT=YES" : "DEFAULT=NO"
        if s.range(of: #"DEFAULT=(YES|NO)"#, options: .regularExpression) != nil {
            s = s.replacingOccurrences(of: #"DEFAULT=(YES|NO)"#, with: targetDefault, options: .regularExpression)
        } else {
            s += ",\(targetDefault)"
        }
        if isDefault {
            if s.range(of: #"AUTOSELECT=(YES|NO)"#, options: .regularExpression) != nil {
                s = s.replacingOccurrences(of: #"AUTOSELECT=(YES|NO)"#, with: "AUTOSELECT=YES", options: .regularExpression)
            } else {
                s += ",AUTOSELECT=YES"
            }
        }
        return s
    }

    private static func defaultHLSFallbackOptions() -> [IPodVideoQualityOption] {
        return [
            IPodVideoQualityOption(id: "auto", label: "Auto", height: 0, maxSize: .zero, peakBitRate: 0, directURL: nil, userAgent: nil),
            IPodVideoQualityOption(id: "1080p", label: "1080p", height: 1080, maxSize: CGSize(width: 1920, height: 1080), peakBitRate: 0, directURL: nil, userAgent: nil),
            IPodVideoQualityOption(id: "720p", label: "720p", height: 720, maxSize: CGSize(width: 1280, height: 720), peakBitRate: 0, directURL: nil, userAgent: nil),
            IPodVideoQualityOption(id: "480p", label: "480p", height: 480, maxSize: CGSize(width: 854, height: 480), peakBitRate: 0, directURL: nil, userAgent: nil),
            IPodVideoQualityOption(id: "360p", label: "360p", height: 360, maxSize: CGSize(width: 640, height: 360), peakBitRate: 0, directURL: nil, userAgent: nil)
        ]
    }

    private static func selectDefaultPortraitQuality(from options: [IPodVideoQualityOption]) -> IPodVideoQualityOption {
        if let exact360 = options.first(where: { $0.height == 360 }) {
            return exact360
        }
        let nonZeroUnder360 = options
            .filter { $0.height > 0 && $0.height <= 360 }
            .sorted { $0.height > $1.height }
        if let best = nonZeroUnder360.first {
            return best
        }
        let positiveNonZero = options
            .filter { $0.height > 0 }
            .sorted { $0.height < $1.height }
        if let smallest = positiveNonZero.first {
            return smallest
        }
        return options.first ?? IPodVideoQualityOption(
            id: "360p",
            label: "360p",
            height: 360,
            maxSize: CGSize(width: 640, height: 360),
            peakBitRate: 0,
            directURL: nil,
            userAgent: nil
        )
    }

    private static func extractHLSAttribute(_ key: String, from line: String) -> String? {
        let token = "\(key)=\""
        guard let startRange = line.range(of: token) else { return nil }
        let rest = line[startRange.upperBound...]
        guard let endQuote = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<endQuote])
    }

    private static func extractHLSRawToken(_ key: String, from line: String) -> String? {
        let token = "\(key)="
        guard let startRange = line.range(of: token) else { return nil }
        let rest = line[startRange.upperBound...]
        let endIdx = rest.firstIndex(where: { $0 == "," || $0 == " " || $0 == "\r" }) ?? rest.endIndex
        return String(rest[..<endIdx]).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }

    private func fetchFreshVisitorData(for client: VideoClientKind, completion: @escaping (String?) -> Void) {
        guard let endpoint = URL(string: "https://www.youtube.com/youtubei/v1/visitor_id?prettyPrint=false") else {
            completion(nil)
            return
        }
        let payload: [String: Any] = [
            "context": ["client": client.context(visitorData: nil)]
        ]
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 7.0
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(client.clientId, forHTTPHeaderField: "X-YouTube-Client-Name")
        req.setValue(client.clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        session.dataTask(with: req) { data, response, error in
            guard error == nil,
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rc = json["responseContext"] as? [String: Any],
                  let vd = rc["visitorData"] as? String, !vd.isEmpty else {
                completion(nil)
                return
            }
            completion(vd)
        }.resume()
    }

    // MARK: - Artwork Helpers
    private func thumbnailCandidateURLs(for item: IPodVideoItem) -> [URL] {
        var urls: [URL] = []
        var seen = Set<String>()
        func appendURL(_ raw: String) {
            let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty, !seen.contains(s), let u = URL(string: s) else { return }
            seen.insert(s)
            urls.append(u)
        }
        let lowerPrimary = item.thumbnailURL.lowercased()
        let isWebp = lowerPrimary.contains("vi_webp") || lowerPrimary.contains(".webp")
        if !isWebp {
            appendURL(item.thumbnailURL)
        }
        appendURL("https://i.ytimg.com/vi/\(item.videoId)/mqdefault.jpg")
        appendURL("https://i.ytimg.com/vi/\(item.videoId)/hqdefault.jpg")
        if isWebp {
            appendURL(item.thumbnailURL)
        }
        return urls
    }

    private func loadArtworksAsync(for items: [IPodVideoItem]) {
        var pending: [(videoId: String, candidates: [URL])] = []
        for item in items {
            let vid = item.videoId
            guard !vid.isEmpty else { continue }
            cacheLock.lock()
            let cached = artworkByVideoId[vid]
            let inFlight = inFlightArtworkIds.contains(vid)
            if cached == nil && !inFlight {
                inFlightArtworkIds.insert(vid)
            }
            cacheLock.unlock()

            if let cached = cached {
                let trackId = "ytvideo_\(vid)"
                DispatchQueue.main.async {
                    self.onVideoArtworkLoaded?(trackId, cached)
                }
                continue
            }
            guard !inFlight else { continue }
            let candidates = thumbnailCandidateURLs(for: item)
            if candidates.isEmpty {
                cacheLock.lock()
                inFlightArtworkIds.remove(vid)
                cacheLock.unlock()
                continue
            }
            pending.append((videoId: vid, candidates: candidates))
        }

        guard !pending.isEmpty else { return }

        var cursor = 0
        let queueLock = NSLock()
        let workerCount = min(6, pending.count)

        func runNext() {
            queueLock.lock()
            guard cursor < pending.count else {
                queueLock.unlock()
                return
            }
            let work = pending[cursor]
            cursor += 1
            queueLock.unlock()

            self.downloadThumbnailWithFallback(
                candidates: work.candidates,
                index: 0,
                videoId: work.videoId
            ) {
                runNext()
            }
        }

        for _ in 0..<workerCount {
            runNext()
        }
    }

    private func downloadThumbnailWithFallback(
        candidates: [URL],
        index: Int,
        videoId: String,
        completion: @escaping () -> Void
    ) {
        guard candidates.indices.contains(index) else {
            cacheLock.lock()
            inFlightArtworkIds.remove(videoId)
            cacheLock.unlock()
            completion()
            return
        }
        let url = candidates[index]
        var req = URLRequest(url: url)
        req.timeoutInterval = 8.0
        req.setValue("image/jpeg,image/png,image/*;q=0.8", forHTTPHeaderField: "Accept")
        thumbnailSession.dataTask(with: req) { [weak self] data, response, error in
            guard let self = self else {
                completion()
                return
            }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if error == nil, (200...299).contains(code),
               let data = data, !data.isEmpty,
               let rawImg = UIImage(data: data) {
                let crisp = self.downsampleVideoThumbnail(rawImg, targetSize: CGSize(width: 384, height: 216))
                self.cacheLock.lock()
                self.inFlightArtworkIds.remove(videoId)
                self.artworkByVideoId[videoId] = crisp
                self.cacheLock.unlock()
                let trackId = "ytvideo_\(videoId)"
                DispatchQueue.main.async {
                    self.onVideoArtworkLoaded?(trackId, crisp)
                }
                completion()
                return
            }

            self.downloadThumbnailWithFallback(
                candidates: candidates,
                index: index + 1,
                videoId: videoId,
                completion: completion
            )
        }.resume()
    }

    private func downsampleVideoThumbnail(_ image: UIImage, targetSize: CGSize) -> UIImage {
        UIGraphicsBeginImageContextWithOptions(targetSize, true, 1.0)
        defer { UIGraphicsEndImageContext() }
        let imgSize = image.size
        guard imgSize.width > 0 && imgSize.height > 0 else {
            image.draw(in: CGRect(origin: .zero, size: targetSize))
            return UIGraphicsGetImageFromCurrentImageContext() ?? image
        }
        let scale = max(targetSize.width / imgSize.width, targetSize.height / imgSize.height)
        let drawW = imgSize.width * scale
        let drawH = imgSize.height * scale
        let drawRect = CGRect(
            x: (targetSize.width - drawW) / 2.0,
            y: (targetSize.height - drawH) / 2.0,
            width: drawW,
            height: drawH
        )
        image.draw(in: drawRect)
        return UIGraphicsGetImageFromCurrentImageContext() ?? image
    }

    private func makeTrack(from item: IPodVideoItem) -> IPodTrack {
        cacheLock.lock()
        cachedVideoItemsById[item.videoId] = item
        cacheLock.unlock()
        return IPodTrack(
            id: "ytvideo_\(item.videoId)",
            title: item.title,
            artist: item.channelName,
            album: "Videos",
            duration: item.duration,
            assetURL: nil,
            mediaItem: nil,
            artworkImage: cachedArtwork(for: item.videoId)
        )
    }
}
