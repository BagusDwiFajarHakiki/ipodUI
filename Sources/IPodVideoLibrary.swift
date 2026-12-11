import UIKit

struct IPodVideoItem: Codable {
    let videoId: String
    let title: String
    let channelName: String
    let duration: TimeInterval
    let thumbnailURL: String
}

struct IPodVideoQualityOption: Equatable {
    let id: String
    let label: String
    let height: Int
    let maxSize: CGSize
    let peakBitRate: Double
    let directURL: URL?
    let userAgent: String?

    static func == (lhs: IPodVideoQualityOption, rhs: IPodVideoQualityOption) -> Bool {
        return lhs.id == rhs.id && lhs.height == rhs.height && lhs.directURL == rhs.directURL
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
    private let feedTargetCount = 36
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
    private let cacheLock = NSLock()
    private let androidVisitorDataLock = NSLock()
    private var androidVisitorData: String?

    private struct VideoWatchHistoryEntry: Codable {
        let videoId: String
        let title: String
        let channelName: String
        var watchCount: Int
        var lastWatchedAt: TimeInterval
    }

    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 10.0
        cfg.timeoutIntervalForResource = 16.0
        cfg.httpMaximumConnectionsPerHost = 6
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

    var allFeedTracks: [IPodTrack] {
        return displayTracks
    }

    func videoItem(forTrackId trackId: String) -> IPodVideoItem? {
        let vid = Self.videoId(fromTrackId: trackId)
        if let f = homeFeedVideos.first(where: { $0.videoId == vid }) { return f }
        return searchResults.first(where: { $0.videoId == vid })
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
              Date().timeIntervalSince(entry.resolvedAt) < 2 * 3600 else {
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
        var removed = false
        if let idx = homeFeedVideos.firstIndex(where: { $0.videoId == vid }) {
            homeFeedVideos.remove(at: idx)
            removed = true
        }
        if let sIdx = searchResults.firstIndex(where: { $0.videoId == vid }) {
            searchResults.remove(at: sIdx)
            removed = true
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

    // MARK: - Watch History & Personalized Home Recommendations (Like Streaming)
    func recordVideoWatch(track: IPodTrack) {
        guard Self.isVideoTrackId(track.id) else { return }
        let vid = Self.videoId(fromTrackId: track.id)
        guard !vid.isEmpty else { return }

        var history = loadWatchHistory()
        let now = Date().timeIntervalSince1970
        if let idx = history.firstIndex(where: { $0.videoId == vid }) {
            history[idx].watchCount += 1
            history[idx].lastWatchedAt = now
        } else {
            history.append(VideoWatchHistoryEntry(
                videoId: vid,
                title: track.title,
                channelName: track.artist,
                watchCount: 1,
                lastWatchedAt: now
            ))
        }
        if history.count > 40 {
            history.sort { $0.lastWatchedAt > $1.lastWatchedAt }
            history = Array(history.prefix(40))
        }
        saveWatchHistory(history)
    }

    private func topWatchSeeds(maxCount: Int) -> [VideoWatchHistoryEntry] {
        let history = loadWatchHistory()
        guard !history.isEmpty else { return [] }
        let now = Date().timeIntervalSince1970
        let ranked = history.sorted { lhs, rhs in
            let lhsDays = max(0.0, (now - lhs.lastWatchedAt) / 86400.0)
            let rhsDays = max(0.0, (now - rhs.lastWatchedAt) / 86400.0)
            let lhsScore = Double(lhs.watchCount) * 3.0 + max(0.0, 2.5 - lhsDays * 0.25)
            let rhsScore = Double(rhs.watchCount) * 3.0 + max(0.0, 2.5 - rhsDays * 0.25)
            return lhsScore > rhsScore
        }
        return Array(ranked.prefix(maxCount))
    }

    private func loadWatchHistory() -> [VideoWatchHistoryEntry] {
        guard let data = UserDefaults.standard.data(forKey: watchHistoryDefaultsKey),
              let list = try? JSONDecoder().decode([VideoWatchHistoryEntry].self, from: data) else {
            return []
        }
        return list
    }

    private func saveWatchHistory(_ list: [VideoWatchHistoryEntry]) {
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: watchHistoryDefaultsKey)
        }
    }

    func refreshFeed(completion: @escaping (Bool) -> Void) {
        isSearchingCatalog = false
        isFetchingVideos = true
        lastFetchWasNetworkError = false
        fetchGeneration += 1
        let activeGen = fetchGeneration

        let seeds = topWatchSeeds(maxCount: 3)
        var pickedQueries: [String] = []
        let queryBatch = min(3, discoveryQueries.count)
        for offset in 0..<queryBatch {
            let idx = (discoveryQueryCursor + offset) % discoveryQueries.count
            pickedQueries.append(discoveryQueries[idx])
        }
        discoveryQueryCursor = (discoveryQueryCursor + 2) % discoveryQueries.count
        pickedQueries.shuffle()

        let group = DispatchGroup()
        let lock = NSLock()
        var priorityItems: [IPodVideoItem] = []
        var discoveryItems: [IPodVideoItem] = []
        var anyHTTP200 = false

        if !seeds.isEmpty {
            let seedIds = Set(seeds.map { $0.videoId })
            for seed in seeds {
                group.enter()
                fetchRelatedVideosRaw(videoId: seed.videoId) { [weak self] related, ok200 in
                    guard let self = self else {
                        group.leave()
                        return
                    }
                    let filtered = related.filter { !seedIds.contains($0.videoId) }
                    if filtered.count >= 4 {
                        lock.lock()
                        if ok200 { anyHTTP200 = true }
                        priorityItems.append(contentsOf: filtered)
                        lock.unlock()
                        group.leave()
                        return
                    }
                    let cleanChannel = seed.channelName.trimmingCharacters(in: .whitespacesAndNewlines)
                    let fallbackQuery = (!cleanChannel.isEmpty && cleanChannel.lowercased() != "youtube")
                        ? cleanChannel
                        : seed.title
                    self.performSearchRequest(query: fallbackQuery) { searchItems, searchOK in
                        lock.lock()
                        if ok200 || searchOK { anyHTTP200 = true }
                        var combined = filtered
                        var seen = Set(combined.map { $0.videoId })
                        for item in searchItems where !seedIds.contains(item.videoId) && !seen.contains(item.videoId) {
                            seen.insert(item.videoId)
                            combined.append(item)
                        }
                        priorityItems.append(contentsOf: combined)
                        lock.unlock()
                        group.leave()
                    }
                }
            }
        }

        for q in pickedQueries {
            group.enter()
            performSearchRequest(query: q) { items, ok200 in
                lock.lock()
                if ok200 { anyHTTP200 = true }
                discoveryItems.append(contentsOf: items)
                lock.unlock()
                group.leave()
            }
        }

        group.notify(queue: .global(qos: .userInitiated)) { [weak self] in
            guard let self = self else {
                DispatchQueue.main.async { completion(false) }
                return
            }

            var finalFeed: [IPodVideoItem] = []
            var seenIds = Set<String>()

            if !priorityItems.isEmpty {
                let shuffledPriority = priorityItems.shuffled()
                let priorityCap = 22
                for item in shuffledPriority where !seenIds.contains(item.videoId) {
                    seenIds.insert(item.videoId)
                    finalFeed.append(item)
                    if finalFeed.count >= priorityCap { break }
                }
            }

            let shuffledDiscovery = discoveryItems.shuffled()
            for item in shuffledDiscovery where !seenIds.contains(item.videoId) {
                seenIds.insert(item.videoId)
                finalFeed.append(item)
                if finalFeed.count >= self.feedTargetCount { break }
            }

            if finalFeed.count < self.feedTargetCount {
                for item in priorityItems where !seenIds.contains(item.videoId) {
                    seenIds.insert(item.videoId)
                    finalFeed.append(item)
                    if finalFeed.count >= self.feedTargetCount { break }
                }
            }

            DispatchQueue.main.async {
                guard activeGen == self.fetchGeneration else {
                    completion(!self.homeFeedVideos.isEmpty)
                    return
                }
                self.isFetchingVideos = false
                if !finalFeed.isEmpty {
                    self.homeFeedVideos = finalFeed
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

    func fetchRelatedRecommendations(
        for seedTrack: IPodTrack,
        excludeVideoIds: Set<String>,
        limit: Int = 20,
        completion: @escaping ([IPodTrack]) -> Void
    ) {
        let vid = Self.videoId(fromTrackId: seedTrack.id)
        guard !vid.isEmpty else {
            DispatchQueue.main.async { completion([]) }
            return
        }
        fetchRelatedVideosRaw(videoId: vid) { [weak self] items, _ in
            guard let self = self else { return }
            let filtered = items
                .filter { !excludeVideoIds.contains($0.videoId) && $0.videoId != vid }
                .prefix(limit)
            let itemArray = Array(filtered)
            self.loadArtworksAsync(for: itemArray)
            let tracks = itemArray.map { self.makeTrack(from: $0) }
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

    private func parseVideoItems(from root: Any) -> [IPodVideoItem] {
        var results: [IPodVideoItem] = []
        var seenIds = Set<String>()

        func traverse(_ node: Any) {
            if let dict = node as? [String: Any] {
                if let vr = dict["videoRenderer"] as? [String: Any],
                   let parsed = parseVideoRenderer(vr),
                   !seenIds.contains(parsed.videoId) {
                    seenIds.insert(parsed.videoId)
                    results.append(parsed)
                }
                if let cvr = dict["compactVideoRenderer"] as? [String: Any],
                   let parsed = parseVideoRenderer(cvr),
                   !seenIds.contains(parsed.videoId) {
                    seenIds.insert(parsed.videoId)
                    results.append(parsed)
                }
                if let lvm = dict["lockupViewModel"] as? [String: Any],
                   let parsed = parseLockupViewModel(lvm),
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

    private func parseVideoRenderer(_ vr: [String: Any]) -> IPodVideoItem? {
        guard let vid = vr["videoId"] as? String, !vid.isEmpty else { return nil }
        if vr["upcomingEventData"] != nil { return nil }

        let title = extractText(from: vr["title"])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !title.isEmpty else { return nil }

        let rawChannel = extractText(from: vr["ownerText"])
            ?? extractText(from: vr["longBylineText"])
            ?? extractText(from: vr["shortBylineText"])
            ?? "YouTube"
        let channel = rawChannel.trimmingCharacters(in: .whitespacesAndNewlines)

        let lengthStr = extractText(from: vr["lengthText"]) ?? ""
        let duration = parseDurationText(lengthStr)
        let badgesText = extractAllBadgeText(from: vr).lowercased()
        let isLive = badgesText.contains("live")
        if duration <= 0 && !isLive {
            return nil
        }

        let thumbURL = pickThumbnailURL(from: vr["thumbnail"]) ?? "https://i.ytimg.com/vi/\(vid)/hqdefault.jpg"
        return IPodVideoItem(
            videoId: vid,
            title: title,
            channelName: channel.isEmpty ? "YouTube" : channel,
            duration: duration,
            thumbnailURL: thumbURL
        )
    }

    private func parseLockupViewModel(_ lvm: [String: Any]) -> IPodVideoItem? {
        guard let vid = lvm["contentId"] as? String, vid.count == 11 else { return nil }
        guard let metaWrapper = lvm["metadata"] as? [String: Any],
              let lockupMeta = metaWrapper["lockupMetadataViewModel"] as? [String: Any],
              let titleObj = lockupMeta["title"] as? [String: Any],
              let title = (titleObj["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else {
            return nil
        }

        var channelName = "YouTube"
        if let metaInner = lockupMeta["metadata"] as? [String: Any],
           let cmvm = metaInner["contentMetadataViewModel"] as? [String: Any],
           let rows = cmvm["metadataRows"] as? [[String: Any]],
           let firstRow = rows.first,
           let parts = firstRow["metadataParts"] as? [[String: Any]],
           let firstPart = parts.first,
           let textObj = firstPart["text"] as? [String: Any],
           let chan = (textObj["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !chan.isEmpty {
            channelName = chan
        }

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

        return IPodVideoItem(
            videoId: vid,
            title: title,
            channelName: channelName,
            duration: duration,
            thumbnailURL: thumbURL
        )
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

    // MARK: - Stream Resolution [Anti-59s Full-Length Video + HLS Multi-Resolution]
    private enum VideoClientKind {
        case ios
        case android

        var clientName: String {
            switch self {
            case .ios: return "IOS"
            case .android: return "ANDROID"
            }
        }

        var clientId: String {
            switch self {
            case .ios: return "5"
            case .android: return "3"
            }
        }

        var clientVersion: String {
            switch self {
            case .ios: return "20.10.4"
            case .android: return "20.14.43"
            }
        }

        var userAgent: String {
            switch self {
            case .ios:
                return "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)"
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
        completion: @escaping (IPodVideoResolutionResult) -> Void
    ) {
        let vid = Self.videoId(fromTrackId: track.id)
        guard !vid.isEmpty else {
            DispatchQueue.main.async {
                completion(.failed(reason: "Invalid Video ID"))
            }
            return
        }

        if !forceRefresh, let cached = cachedResolvedStream(for: track) {
            DispatchQueue.main.async {
                completion(.playable(cached))
            }
            return
        }

        let attempts: [VideoAttempt] = [
            VideoAttempt(client: .ios, refreshAndroidVisitorData: false, omitVisitorData: true),
            VideoAttempt(client: .android, refreshAndroidVisitorData: forceRefresh, omitVisitorData: false),
            VideoAttempt(client: .android, refreshAndroidVisitorData: true, omitVisitorData: false),
            VideoAttempt(client: .android, refreshAndroidVisitorData: true, omitVisitorData: false),
            VideoAttempt(client: .android, refreshAndroidVisitorData: true, omitVisitorData: false),
            VideoAttempt(client: .android, refreshAndroidVisitorData: true, omitVisitorData: false),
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

                if client == .ios {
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
                    if let usedVD = visitorData, !usedVD.isEmpty {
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

                if let usedVD = visitorData, !usedVD.isEmpty {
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
            execute(visitorData: nil)
        case .android:
            if attempt.omitVisitorData {
                execute(visitorData: nil)
            } else if attempt.refreshAndroidVisitorData {
                fetchFreshAndroidVisitorData { execute(visitorData: $0) }
            } else {
                androidVisitorDataLock.lock()
                let cachedVD = androidVisitorData
                androidVisitorDataLock.unlock()
                if let vd = cachedVD, !vd.isEmpty {
                    execute(visitorData: vd)
                } else {
                    fetchFreshAndroidVisitorData { execute(visitorData: $0) }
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
        let underOrEqual480 = candidates.filter { $0.height <= 480 }
        if let bestUnder480 = underOrEqual480.last {
            return bestUnder480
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

            let lines = body.components(separatedBy: .newlines)
            var audioCandidates: [(groupId: String, uri: URL)] = []
            var bestBandwidthByHeight: [Int: (width: Int, bandwidth: Double, isAVC: Bool)] = [:]

            for line in lines {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("#EXT-X-MEDIA:") && trimmed.contains("TYPE=AUDIO") {
                    if let uriStr = Self.extractHLSAttribute("URI", from: trimmed),
                       let audioURL = URL(string: uriStr) {
                        let gid = Self.extractHLSAttribute("GROUP-ID", from: trimmed) ?? ""
                        audioCandidates.append((gid, audioURL))
                    }
                } else if trimmed.hasPrefix("#EXT-X-STREAM-INF:") {
                    guard let resStr = Self.extractHLSRawToken("RESOLUTION", from: trimmed) else { continue }
                    let dims = resStr.split(separator: "x").compactMap { Int($0) }
                    guard dims.count == 2, dims[1] >= 144 else { continue }
                    let width = dims[0]
                    let height = dims[1]
                    let bw = Double(Self.extractHLSRawToken("BANDWIDTH", from: trimmed) ?? "") ?? 0
                    let codecs = (Self.extractHLSAttribute("CODECS", from: trimmed) ?? "").lowercased()
                    let isAVC = codecs.contains("avc1")

                    if let existing = bestBandwidthByHeight[height] {
                        if (isAVC && !existing.isAVC) || (isAVC == existing.isAVC && bw > existing.bandwidth) {
                            bestBandwidthByHeight[height] = (width, bw, isAVC)
                        }
                    } else {
                        bestBandwidthByHeight[height] = (width, bw, isAVC)
                    }
                }
            }

            let preferredAudioURL = audioCandidates.sorted {
                let g0 = Int($0.groupId) ?? 0
                let g1 = Int($1.groupId) ?? 0
                return g0 > g1
            }.first?.uri

            var options: [IPodVideoQualityOption] = [
                IPodVideoQualityOption(
                    id: "auto",
                    label: "Auto",
                    height: 0,
                    maxSize: .zero,
                    peakBitRate: 0,
                    directURL: nil,
                    userAgent: nil
                )
            ]

            let sortedHeights = bestBandwidthByHeight.keys.filter { $0 <= 1080 }.sorted(by: >)
            let heightsToUse = sortedHeights.isEmpty ? bestBandwidthByHeight.keys.sorted(by: >) : sortedHeights
            for h in heightsToUse {
                if let info = bestBandwidthByHeight[h] {
                    options.append(IPodVideoQualityOption(
                        id: "\(h)p",
                        label: "\(h)p",
                        height: h,
                        maxSize: CGSize(width: info.width, height: h),
                        peakBitRate: info.bandwidth > 0 ? info.bandwidth * 1.12 : 0,
                        directURL: nil,
                        userAgent: nil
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

    private static func defaultHLSFallbackOptions() -> [IPodVideoQualityOption] {
        return [
            IPodVideoQualityOption(id: "auto", label: "Auto", height: 0, maxSize: .zero, peakBitRate: 0, directURL: nil, userAgent: nil),
            IPodVideoQualityOption(id: "1080p", label: "1080p", height: 1080, maxSize: CGSize(width: 1920, height: 1080), peakBitRate: 4_800_000, directURL: nil, userAgent: nil),
            IPodVideoQualityOption(id: "720p", label: "720p", height: 720, maxSize: CGSize(width: 1280, height: 720), peakBitRate: 1_800_000, directURL: nil, userAgent: nil),
            IPodVideoQualityOption(id: "480p", label: "480p", height: 480, maxSize: CGSize(width: 854, height: 480), peakBitRate: 950_000, directURL: nil, userAgent: nil),
            IPodVideoQualityOption(id: "360p", label: "360p", height: 360, maxSize: CGSize(width: 640, height: 360), peakBitRate: 650_000, directURL: nil, userAgent: nil)
        ]
    }

    private static func selectDefaultPortraitQuality(from options: [IPodVideoQualityOption]) -> IPodVideoQualityOption {
        if let exact480 = options.first(where: { $0.height == 480 }) {
            return exact480
        }
        let nonZeroUnder480 = options
            .filter { $0.height > 0 && $0.height <= 480 }
            .sorted { $0.height > $1.height }
        if let best = nonZeroUnder480.first {
            return best
        }
        return options.first ?? IPodVideoQualityOption(
            id: "480p",
            label: "480p",
            height: 480,
            maxSize: CGSize(width: 854, height: 480),
            peakBitRate: 950_000,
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

    private func fetchFreshAndroidVisitorData(completion: @escaping (String?) -> Void) {
        guard let endpoint = URL(string: "https://www.youtube.com/youtubei/v1/visitor_id?prettyPrint=false") else {
            completion(nil)
            return
        }
        let client = VideoClientKind.android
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
    private func loadArtworksAsync(for items: [IPodVideoItem]) {
        for item in items {
            let vid = item.videoId
            cacheLock.lock()
            let alreadyCached = artworkByVideoId[vid] != nil || inFlightArtworkIds.contains(vid)
            if !alreadyCached {
                inFlightArtworkIds.insert(vid)
            }
            cacheLock.unlock()
            guard !alreadyCached, let url = URL(string: item.thumbnailURL) else { continue }

            session.dataTask(with: url) { [weak self] data, _, _ in
                guard let self = self else { return }
                let image = data.flatMap { UIImage(data: $0) }
                self.cacheLock.lock()
                self.inFlightArtworkIds.remove(vid)
                if let image = image {
                    self.artworkByVideoId[vid] = image
                }
                self.cacheLock.unlock()

                if let image = image {
                    let trackId = "ytvideo_\(vid)"
                    DispatchQueue.main.async {
                        self.onVideoArtworkLoaded?(trackId, image)
                    }
                }
            }.resume()
        }
    }

    private func makeTrack(from item: IPodVideoItem) -> IPodTrack {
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
