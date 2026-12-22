import UIKit

struct IPodPodcastShow: Codable, Equatable {
    let id: String
    let title: String
    let author: String
    let feedURL: String
    let artworkURL: String
}

struct IPodPodcastEpisode: Codable, Equatable {
    let id: String
    let showId: String
    let title: String
    let audioURL: String
    let duration: TimeInterval
    let episodeLabel: String
    let publishedAt: TimeInterval?
}

final class IPodPodcastLibrary {
    static let shared = IPodPodcastLibrary()

    var onArtworkLoaded: ((String, UIImage) -> Void)?

    private(set) var savedShows: [IPodPodcastShow] = []
    private(set) var searchShows: [IPodPodcastShow] = []
    private(set) var discoveryShows: [IPodPodcastShow] = []
    private(set) var isSearchingCatalog = false
    private(set) var isShowingDiscovery = false
    private(set) var isFetchingShows = false
    private(set) var isFetchingEpisodes = false
    private(set) var lastFetchWasNetworkError = false

    private var episodesByShowId: [String: [IPodPodcastEpisode]] = [:]
    private var artworkByURL: [String: UIImage] = [:]
    private var placeholderById: [String: UIImage] = [:]
    private var inFlightArtURLs = Set<String>()
    private var fetchGeneration: Int = 0
    private var episodeFetchGeneration: Int = 0
    private var progressByEpisodeId: [String: TimeInterval] = [:]
    private var listenCountsByShowId: [String: Int] = [:]
    private var discoveryQueryCursor: Int = 0
    private let discoveryQueries = [
        "podcast indonesia",
        "podcast teknologi",
        "podcast komedi indonesia",
        "podcast bisnis indonesia",
        "podcast horor indonesia",
        "podcast sejarah cerita",
        "podcast edukasi sains",
        "podcast obrolan santai"
    ]
    private let lock = NSLock()

    private let savedDefaultsKey = "ipod_saved_podcasts_v1"
    private let progressDefaultsKey = "ipod_podcast_progress_v1"
    private let listenCountsDefaultsKey = "ipod_podcast_listen_counts_v1"

    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 10.0
        cfg.timeoutIntervalForResource = 16.0
        cfg.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: cfg)
    }()

    private init() {
        savedShows = loadSavedShows()
        progressByEpisodeId = loadSavedProgress()
        listenCountsByShowId = UserDefaults.standard.dictionary(forKey: listenCountsDefaultsKey) as? [String: Int] ?? [:]
        loadArtworksAsync(for: savedShows)
    }

    static func isShowTrackId(_ trackId: String) -> Bool {
        return trackId.hasPrefix("podshow_")
    }

    static func isEpisodeTrackId(_ trackId: String) -> Bool {
        return trackId.hasPrefix("podcast_")
    }

    static func showId(fromTrackId trackId: String) -> String {
        if trackId.hasPrefix("podshow_") {
            return String(trackId.dropFirst("podshow_".count))
        }
        return trackId
    }

    static func episodeId(fromTrackId trackId: String) -> String {
        if trackId.hasPrefix("podcast_") {
            return String(trackId.dropFirst("podcast_".count))
        }
        return trackId
    }

    var displayShowTracks: [IPodTrack] {
        let list: [IPodPodcastShow]
        if isSearchingCatalog {
            list = searchShows
        } else if isShowingDiscovery {
            list = discoveryShows
        } else {
            list = savedShows
        }
        return list.map { makeTrack(from: $0) }
    }

    func show(forTrackId trackId: String) -> IPodPodcastShow? {
        let sid = Self.showId(fromTrackId: trackId)
        if let s = savedShows.first(where: { $0.id == sid }) { return s }
        if let s = discoveryShows.first(where: { $0.id == sid }) { return s }
        return searchShows.first(where: { $0.id == sid })
    }

    func show(withId showId: String) -> IPodPodcastShow? {
        if let s = savedShows.first(where: { $0.id == showId }) { return s }
        if let s = discoveryShows.first(where: { $0.id == showId }) { return s }
        return searchShows.first(where: { $0.id == showId })
    }

    func recordShowListen(forEpisodeTrackId trackId: String) {
        let epId = Self.episodeId(fromTrackId: trackId)
        let sid = epId.components(separatedBy: "_").first ?? ""
        guard !sid.isEmpty else { return }
        lock.lock()
        listenCountsByShowId[sid] = (listenCountsByShowId[sid] ?? 0) + 1
        let snap = listenCountsByShowId
        lock.unlock()
        UserDefaults.standard.set(snap, forKey: listenCountsDefaultsKey)
    }

    func isSaved(trackId: String) -> Bool {
        let sid = Self.showId(fromTrackId: trackId)
        return savedShows.contains(where: { $0.id == sid })
    }

    @discardableResult
    func toggleSavedShow(forTrackId trackId: String) -> Bool? {
        guard let target = show(forTrackId: trackId) else { return nil }
        if let idx = savedShows.firstIndex(where: { $0.id == target.id }) {
            savedShows.remove(at: idx)
            persistSavedShows()
            return false
        }
        savedShows.append(target)
        savedShows.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        persistSavedShows()
        loadArtworksAsync(for: [target])
        return true
    }

    @discardableResult
    func restoreMainCatalogAfterSearch() -> Bool {
        isSearchingCatalog = false
        isShowingDiscovery = false
        isFetchingShows = false
        searchShows = []
        lastFetchWasNetworkError = false
        loadArtworksAsync(for: savedShows)
        return true
    }

    func discoverRecommendedShows(completion: @escaping (Bool) -> Void) {
        isSearchingCatalog = false
        isShowingDiscovery = true
        isFetchingShows = true
        lastFetchWasNetworkError = false
        fetchGeneration &+= 1
        let activeGen = fetchGeneration

        var terms: [String] = []
        let topShows = savedShows.sorted {
            (listenCountsByShowId[$0.id] ?? 0) > (listenCountsByShowId[$1.id] ?? 0)
        }
        for show in topShows.prefix(2) {
            let author = show.author.trimmingCharacters(in: .whitespacesAndNewlines)
            if author.count >= 3 && author.lowercased() != "podcast" {
                terms.append(author)
            } else {
                let firstWord = show.title.split(separator: " ").prefix(2).joined(separator: " ")
                if firstWord.count >= 3 {
                    terms.append(firstWord)
                }
            }
        }
        let q1 = discoveryQueries[discoveryQueryCursor % discoveryQueries.count]
        discoveryQueryCursor = (discoveryQueryCursor + 1) % discoveryQueries.count
        let q2 = discoveryQueries[discoveryQueryCursor % discoveryQueries.count]
        discoveryQueryCursor = (discoveryQueryCursor + 1) % discoveryQueries.count
        terms.append(q1)
        terms.append(q2)

        let group = DispatchGroup()
        let resultLock = NSLock()
        var collected: [IPodPodcastShow] = []
        var seenIds = Set<String>(savedShows.map { $0.id })
        var anyHTTP200 = false

        for term in terms {
            var components = URLComponents(string: "https://itunes.apple.com/search")
            components?.queryItems = [
                URLQueryItem(name: "media", value: "podcast"),
                URLQueryItem(name: "entity", value: "podcast"),
                URLQueryItem(name: "limit", value: "15"),
                URLQueryItem(name: "term", value: term)
            ]
            guard let url = components?.url else { continue }
            group.enter()
            var req = URLRequest(url: url)
            req.timeoutInterval = 10.0
            session.dataTask(with: req) { data, response, error in
                defer { group.leave() }
                guard error == nil,
                      let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                      let data = data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let results = json["results"] as? [[String: Any]] else {
                    return
                }
                resultLock.lock()
                anyHTTP200 = true
                for item in results {
                    guard let feedURL = (item["feedUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !feedURL.isEmpty,
                          let title = (item["collectionName"] as? String ?? item["trackName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !title.isEmpty else {
                        continue
                    }
                    let rawId: String
                    if let colId = item["collectionId"] as? NSNumber {
                        rawId = colId.stringValue
                    } else {
                        rawId = String(abs(feedURL.hashValue))
                    }
                    guard !seenIds.contains(rawId) else { continue }
                    seenIds.insert(rawId)
                    let author = (item["artistName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Podcast"
                    let artURL = (item["artworkUrl600"] as? String) ?? (item["artworkUrl100"] as? String) ?? ""
                    collected.append(IPodPodcastShow(
                        id: rawId,
                        title: title,
                        author: author.isEmpty ? "Podcast" : author,
                        feedURL: feedURL,
                        artworkURL: artURL
                    ))
                }
                resultLock.unlock()
            }.resume()
        }

        group.notify(queue: .main) { [weak self] in
            guard let self = self, self.fetchGeneration == activeGen else { return }
            self.isFetchingShows = false
            if !anyHTTP200 && collected.isEmpty {
                self.lastFetchWasNetworkError = true
                self.discoveryShows = []
                completion(false)
                return
            }
            let shuffled = Array(collected.shuffled().prefix(30))
            self.lastFetchWasNetworkError = false
            self.discoveryShows = shuffled
            self.loadArtworksAsync(for: shuffled)
            completion(!shuffled.isEmpty)
        }
    }

    func cachedEpisodeTracks(for show: IPodPodcastShow) -> [IPodTrack] {
        lock.lock()
        let eps = episodesByShowId[show.id] ?? []
        lock.unlock()
        return eps.map { makeTrack(from: $0, show: show) }
    }

    func savedProgress(forEpisodeTrackId trackId: String) -> TimeInterval {
        let epId = Self.episodeId(fromTrackId: trackId)
        lock.lock()
        let sec = progressByEpisodeId[epId] ?? 0
        lock.unlock()
        return sec
    }

    func saveProgress(seconds: TimeInterval, duration: TimeInterval, forEpisodeTrackId trackId: String) {
        guard Self.isEpisodeTrackId(trackId), seconds.isFinite else { return }
        let epId = Self.episodeId(fromTrackId: trackId)
        lock.lock()
        if duration.isFinite && duration > 30 && seconds >= duration - 15 {
            progressByEpisodeId.removeValue(forKey: epId)
        } else if seconds >= 5 {
            progressByEpisodeId[epId] = seconds
        } else {
            progressByEpisodeId.removeValue(forKey: epId)
        }
        let snapshot = progressByEpisodeId
        lock.unlock()
        UserDefaults.standard.set(snapshot, forKey: progressDefaultsKey)
    }

    func searchPodcasts(query: String, completion: @escaping (Bool) -> Void) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            completion(false)
            return
        }
        isSearchingCatalog = true
        isFetchingShows = true
        lastFetchWasNetworkError = false
        fetchGeneration &+= 1
        let activeGen = fetchGeneration

        var components = URLComponents(string: "https://itunes.apple.com/search")
        components?.queryItems = [
            URLQueryItem(name: "media", value: "podcast"),
            URLQueryItem(name: "entity", value: "podcast"),
            URLQueryItem(name: "limit", value: "25"),
            URLQueryItem(name: "term", value: trimmed)
        ]
        guard let url = components?.url else {
            isFetchingShows = false
            lastFetchWasNetworkError = true
            completion(false)
            return
        }

        var req = URLRequest(url: url)
        req.timeoutInterval = 10.0
        session.dataTask(with: req) { [weak self] data, response, error in
            guard let self = self else { return }
            guard error == nil,
                  let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = json["results"] as? [[String: Any]] else {
                DispatchQueue.main.async {
                    guard self.fetchGeneration == activeGen else { return }
                    self.isFetchingShows = false
                    self.searchShows = []
                    self.lastFetchWasNetworkError = true
                    completion(false)
                }
                return
            }

            var parsed: [IPodPodcastShow] = []
            var seen = Set<String>()
            for item in results {
                guard let feedURL = (item["feedUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !feedURL.isEmpty,
                      let title = (item["collectionName"] as? String ?? item["trackName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !title.isEmpty else {
                    continue
                }
                let rawId: String
                if let colId = item["collectionId"] as? NSNumber {
                    rawId = colId.stringValue
                } else {
                    rawId = String(abs(feedURL.hashValue))
                }
                guard !seen.contains(rawId) else { continue }
                seen.insert(rawId)
                let author = (item["artistName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Podcast"
                let artURL = (item["artworkUrl600"] as? String) ?? (item["artworkUrl100"] as? String) ?? ""
                parsed.append(IPodPodcastShow(
                    id: rawId,
                    title: title,
                    author: author.isEmpty ? "Podcast" : author,
                    feedURL: feedURL,
                    artworkURL: artURL
                ))
            }

            DispatchQueue.main.async {
                guard self.fetchGeneration == activeGen else { return }
                self.isFetchingShows = false
                self.lastFetchWasNetworkError = false
                self.searchShows = parsed
                self.loadArtworksAsync(for: parsed)
                completion(!parsed.isEmpty)
            }
        }.resume()
    }

    func fetchEpisodes(for show: IPodPodcastShow, forceRefresh: Bool = false, completion: @escaping ([IPodTrack], Bool) -> Void) {
        if !forceRefresh {
            lock.lock()
            let cached = episodesByShowId[show.id]
            lock.unlock()
            if let cached = cached, !cached.isEmpty {
                loadArtworksAsync(for: [show])
                completion(cached.map { makeTrack(from: $0, show: show) }, true)
                return
            }
        }

        guard let url = URL(string: show.feedURL) else {
            lastFetchWasNetworkError = true
            completion([], false)
            return
        }

        isFetchingEpisodes = true
        lastFetchWasNetworkError = false
        episodeFetchGeneration &+= 1
        let activeGen = episodeFetchGeneration

        var req = URLRequest(url: url)
        req.timeoutInterval = 14.0
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 12_5_8 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")

        session.dataTask(with: req) { [weak self] data, response, error in
            guard let self = self else { return }
            guard error == nil,
                  let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let data = data else {
                DispatchQueue.main.async {
                    guard self.episodeFetchGeneration == activeGen else { return }
                    self.isFetchingEpisodes = false
                    self.lastFetchWasNetworkError = true
                    completion([], false)
                }
                return
            }

            let parserDelegate = PodcastRSSParserDelegate(showId: show.id)
            let parser = XMLParser(data: data)
            parser.delegate = parserDelegate
            parser.parse()
            let episodes = parserDelegate.finalizeEpisodes()

            DispatchQueue.main.async {
                guard self.episodeFetchGeneration == activeGen else { return }
                self.isFetchingEpisodes = false
                self.lastFetchWasNetworkError = false
                self.lock.lock()
                self.episodesByShowId[show.id] = episodes
                self.lock.unlock()
                self.loadArtworksAsync(for: [show])
                completion(episodes.map { self.makeTrack(from: $0, show: show) }, !episodes.isEmpty)
            }
        }.resume()
    }

    func refreshAllSavedShowFeeds(completion: @escaping () -> Void) {
        let shows = savedShows
        guard !shows.isEmpty else {
            completion()
            return
        }
        let group = DispatchGroup()
        for s in shows {
            group.enter()
            fetchEpisodes(for: s, forceRefresh: true) { _, _ in
                group.leave()
            }
        }
        group.notify(queue: .main) {
            completion()
        }
    }

    func artwork(for show: IPodPodcastShow) -> UIImage {
        lock.lock()
        if !show.artworkURL.isEmpty, let cached = artworkByURL[show.artworkURL] {
            lock.unlock()
            return cached
        }
        if let ph = placeholderById[show.id] {
            lock.unlock()
            return ph
        }
        lock.unlock()

        let created = makePlaceholderArtwork(title: show.title, seed: show.id)
        lock.lock()
        placeholderById[show.id] = created
        lock.unlock()
        return created
    }

    private func loadArtworksAsync(for shows: [IPodPodcastShow]) {
        for show in shows {
            let urlStr = show.artworkURL
            guard !urlStr.isEmpty, let url = URL(string: urlStr) else { continue }
            lock.lock()
            if artworkByURL[urlStr] != nil || inFlightArtURLs.contains(urlStr) {
                lock.unlock()
                continue
            }
            inFlightArtURLs.insert(urlStr)
            lock.unlock()

            session.dataTask(with: url) { [weak self] data, response, error in
                guard let self = self else { return }
                defer {
                    self.lock.lock()
                    self.inFlightArtURLs.remove(urlStr)
                    self.lock.unlock()
                }
                guard error == nil,
                      let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                      let data = data,
                      let img = UIImage(data: data) else {
                    return
                }
                let downsampled = self.downsampleImage(img, maxSide: 320)
                self.lock.lock()
                self.artworkByURL[urlStr] = downsampled
                let eps = self.episodesByShowId[show.id] ?? []
                self.lock.unlock()

                DispatchQueue.main.async {
                    self.onArtworkLoaded?("podshow_\(show.id)", downsampled)
                    for ep in eps {
                        self.onArtworkLoaded?("podcast_\(ep.id)", downsampled)
                    }
                }
            }.resume()
        }
    }

    private func makeTrack(from show: IPodPodcastShow) -> IPodTrack {
        return IPodTrack(
            id: "podshow_\(show.id)",
            title: show.title,
            artist: show.author,
            album: "Podcast",
            duration: 0,
            assetURL: nil,
            mediaItem: nil,
            artworkImage: artwork(for: show)
        )
    }

    private func makeTrack(from episode: IPodPodcastEpisode, show: IPodPodcastShow) -> IPodTrack {
        return IPodTrack(
            id: "podcast_\(episode.id)",
            title: episode.title,
            artist: episode.episodeLabel,
            album: show.title,
            duration: episode.duration,
            assetURL: URL(string: episode.audioURL),
            mediaItem: nil,
            artworkImage: artwork(for: show)
        )
    }

    private func downsampleImage(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let size = image.size
        let maxDim = max(size.width, size.height)
        guard maxDim > maxSide, maxDim > 0 else { return image }
        let scale = maxSide / maxDim
        let target = CGSize(width: max(1, floor(size.width * scale)), height: max(1, floor(size.height * scale)))
        UIGraphicsBeginImageContextWithOptions(target, false, 1.0)
        image.draw(in: CGRect(origin: .zero, size: target))
        let result = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()
        return result ?? image
    }

    private func makePlaceholderArtwork(title: String, seed: String) -> UIImage {
        let size = CGSize(width: 220, height: 220)
        UIGraphicsBeginImageContextWithOptions(size, true, 0)
        defer { UIGraphicsEndImageContext() }
        let ctx = UIGraphicsGetCurrentContext()
        let hue = CGFloat(abs(seed.hashValue) % 360) / 360.0
        let c1 = UIColor(hue: hue, saturation: 0.55, brightness: 0.42, alpha: 1.0)
        let c2 = UIColor(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1.0), saturation: 0.65, brightness: 0.22, alpha: 1.0)
        if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [c1.cgColor, c2.cgColor] as CFArray, locations: [0, 1]) {
            ctx?.drawLinearGradient(grad, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
        }
        let initials = title.split(separator: " ").prefix(2).compactMap { $0.first.map { String($0).uppercased() } }.joined()
        let label = initials.isEmpty ? "PD" : initials
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 54, weight: .bold),
            .foregroundColor: UIColor(white: 1.0, alpha: 0.90)
        ]
        let txtSize = (label as NSString).size(withAttributes: attrs)
        (label as NSString).draw(
            at: CGPoint(x: (size.width - txtSize.width) / 2.0, y: (size.height - txtSize.height) / 2.0),
            withAttributes: attrs
        )
        return UIGraphicsGetImageFromCurrentImageContext() ?? UIImage()
    }

    private func loadSavedShows() -> [IPodPodcastShow] {
        guard let data = UserDefaults.standard.data(forKey: savedDefaultsKey),
              let list = try? JSONDecoder().decode([IPodPodcastShow].self, from: data) else {
            return []
        }
        return list
    }

    private func persistSavedShows() {
        if let data = try? JSONEncoder().encode(savedShows) {
            UserDefaults.standard.set(data, forKey: savedDefaultsKey)
        }
    }

    private func loadSavedProgress() -> [String: TimeInterval] {
        return UserDefaults.standard.dictionary(forKey: progressDefaultsKey) as? [String: TimeInterval] ?? [:]
    }
}

private final class PodcastRSSParserDelegate: NSObject, XMLParserDelegate {
    private let showId: String
    private var inItem = false
    private var currentElement = ""
    private var curTitle = ""
    private var curGuid = ""
    private var curAudioURL = ""
    private var curDuration = ""
    private var curEpisodeNumber = ""
    private var curPubDate = ""

    private struct RawEpisode {
        let id: String
        let title: String
        let audioURL: String
        let duration: TimeInterval
        let explicitNumber: String
        let publishedAt: TimeInterval?
    }

    private var rawEpisodes: [RawEpisode] = []

    init(showId: String) {
        self.showId = showId
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let name = elementName.lowercased()
        currentElement = name
        if name == "item" {
            inItem = true
            curTitle = ""
            curGuid = ""
            curAudioURL = ""
            curDuration = ""
            curEpisodeNumber = ""
            curPubDate = ""
        } else if inItem && name == "enclosure" {
            if let url = attributeDict["url"], !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                curAudioURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inItem else { return }
        switch currentElement {
        case "title":
            curTitle += string
        case "guid":
            curGuid += string
        case "itunes:duration", "duration":
            curDuration += string
        case "itunes:episode":
            curEpisodeNumber += string
        case "pubdate":
            curPubDate += string
        default:
            break
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let name = elementName.lowercased()
        if name == "item" && inItem {
            inItem = false
            let title = curTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let audioURL = curAudioURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, !audioURL.isEmpty else { return }
            let rawKey = curGuid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? audioURL : curGuid.trimmingCharacters(in: .whitespacesAndNewlines)
            let safeId = Self.stableEpisodeId(showId: showId, rawKey: rawKey)
            let duration = Self.parseDuration(curDuration.trimmingCharacters(in: .whitespacesAndNewlines))
            let explicitNum = curEpisodeNumber.trimmingCharacters(in: .whitespacesAndNewlines)
            let pubTs = Self.parsePubDate(curPubDate.trimmingCharacters(in: .whitespacesAndNewlines))
            rawEpisodes.append(RawEpisode(
                id: safeId,
                title: title,
                audioURL: audioURL,
                duration: duration,
                explicitNumber: explicitNum,
                publishedAt: pubTs
            ))
        }
        currentElement = ""
    }

    func finalizeEpisodes() -> [IPodPodcastEpisode] {
        let total = rawEpisodes.count
        var result: [IPodPodcastEpisode] = []
        result.reserveCapacity(min(total, 120))
        let maxCount = min(total, 120)
        for idx in 0..<maxCount {
            let raw = rawEpisodes[idx]
            let label: String
            if !raw.explicitNumber.isEmpty {
                label = "Episode \(raw.explicitNumber)"
            } else {
                label = "Episode \(total - idx)"
            }
            result.append(IPodPodcastEpisode(
                id: raw.id,
                showId: showId,
                title: raw.title,
                audioURL: raw.audioURL,
                duration: raw.duration,
                episodeLabel: label,
                publishedAt: raw.publishedAt
            ))
        }
        return result
    }

    private static func stableEpisodeId(showId: String, rawKey: String) -> String {
        var hash: UInt64 = 14695981039346656037
        for byte in "\(showId)|\(rawKey)".utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return "\(showId)_\(String(hash, radix: 36))"
    }

    private static func parseDuration(_ raw: String) -> TimeInterval {
        guard !raw.isEmpty else { return 0 }
        if !raw.contains(":") {
            return TimeInterval(raw) ?? 0
        }
        let parts = raw.split(separator: ":").compactMap { Double($0) }
        if parts.count == 3 {
            return parts[0] * 3600 + parts[1] * 60 + parts[2]
        } else if parts.count == 2 {
            return parts[0] * 60 + parts[1]
        }
        return 0
    }

    private static func parsePubDate(_ raw: String) -> TimeInterval? {
        guard !raw.isEmpty else { return nil }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        for fmt in ["EEE, dd MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm:ss zzz", "dd MMM yyyy HH:mm:ss Z"] {
            df.dateFormat = fmt
            if let d = df.date(from: raw) {
                return d.timeIntervalSince1970
            }
        }
        return nil
    }
}
