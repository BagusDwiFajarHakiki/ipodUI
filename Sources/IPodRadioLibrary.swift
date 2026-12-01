import UIKit

struct IPodRadioStation: Codable {
    let stationuuid: String
    let name: String
    let streamURL: String
    let country: String
    let tags: String
    let faviconURL: String
}

final class IPodRadioLibrary {
    static let shared = IPodRadioLibrary()

    var onStationArtworkLoaded: ((String, UIImage) -> Void)?

    private(set) var savedStations: [IPodRadioStation] = []
    private(set) var browseStations: [IPodRadioStation] = []
    private(set) var searchStationsList: [IPodRadioStation] = []
    private(set) var isSearchingCatalog = false
    private(set) var isFetchingStations = false
    private(set) var lastFetchWasNetworkError = false

    private let savedDefaultsKey = "ipod_saved_radio_stations_v1"
    private let apiMirrors = [
        "https://de1.api.radio-browser.info",
        "https://nl1.api.radio-browser.info",
        "https://at1.api.radio-browser.info"
    ]
    private var fetchGeneration: Int = 0
    private var artworkByURL: [String: UIImage] = [:]
    private var placeholderById: [String: UIImage] = [:]
    private var inFlightArtURLs = Set<String>()
    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 8.0
        cfg.timeoutIntervalForResource = 12.0
        cfg.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: cfg)
    }()

    private let presetStations: [IPodRadioStation] = [
        IPodRadioStation(
            stationuuid: "rri_pro1_jakarta_preset",
            name: "RRI Pro 1 Jakarta",
            streamURL: "https://stream-node2.rri.co.id/streaming/17/9317/rricirebonpro1.mp3",
            country: "Indonesia",
            tags: "News, Talk, Culture",
            faviconURL: ""
        ),
        IPodRadioStation(
            stationuuid: "rri_pro2_jakarta_preset",
            name: "RRI Pro 2 Jakarta",
            streamURL: "http://pvstreaming.rri.co.id:9025/rrijakartapro2.mp3",
            country: "Indonesia",
            tags: "Pop, Top 40, Youth",
            faviconURL: ""
        ),
        IPodRadioStation(
            stationuuid: "rri_pro1_bandung_preset",
            name: "RRI Pro 1 Bandung",
            streamURL: "http://pvstreaming.rri.co.id:9015/web-rribandungpro1.mp3",
            country: "Indonesia",
            tags: "Regional, Music, Talk",
            faviconURL: ""
        ),
        IPodRadioStation(
            stationuuid: "rri_pro2_bandung_preset",
            name: "RRI Pro 2 Bandung",
            streamURL: "http://pvstreaming.rri.co.id:9015/web-rribandungpro2.mp3",
            country: "Indonesia",
            tags: "Pop, Indie, Youth",
            faviconURL: ""
        )
    ]

    private init() {
        savedStations = loadSavedStations()
        browseStations = presetStations
    }

    var hasSavedStations: Bool {
        return !savedStations.isEmpty
    }

    var displayTracks: [IPodTrack] {
        let stations: [IPodRadioStation]
        if isSearchingCatalog {
            stations = searchStationsList
        } else {
            let savedIds = Set(savedStations.map { $0.stationuuid })
            let extra = browseStations.filter { !savedIds.contains($0.stationuuid) }
            stations = savedStations + extra
        }
        return stations.map { makeTrack(from: $0) }
    }

    func isSaved(trackId: String) -> Bool {
        let uuid = stationUUID(fromTrackId: trackId)
        return savedStations.contains(where: { $0.stationuuid == uuid })
    }

    func station(forTrackId trackId: String) -> IPodRadioStation? {
        let uuid = stationUUID(fromTrackId: trackId)
        if let s = savedStations.first(where: { $0.stationuuid == uuid }) { return s }
        if let s = searchStationsList.first(where: { $0.stationuuid == uuid }) { return s }
        return browseStations.first(where: { $0.stationuuid == uuid })
    }

    @discardableResult
    func toggleSavedStation(forTrackId trackId: String) -> Bool? {
        guard let station = station(forTrackId: trackId) else { return nil }
        if let existingIdx = savedStations.firstIndex(where: { $0.stationuuid == station.stationuuid }) {
            savedStations.remove(at: existingIdx)
            persistSavedStations()
            return false
        } else {
            savedStations.insert(station, at: 0)
            persistSavedStations()
            return true
        }
    }

    @discardableResult
    func restoreMainCatalogAfterSearch() -> Bool {
        isSearchingCatalog = false
        searchStationsList = []
        lastFetchWasNetworkError = false
        return !browseStations.isEmpty || !savedStations.isEmpty
    }

    func fetchCatalogIfNeeded(forceRefresh: Bool = false, completion: @escaping (Bool) -> Void) {
        isSearchingCatalog = false
        if !forceRefresh && browseStations.count > presetStations.count {
            loadArtworksAsync(for: savedStations + browseStations)
            DispatchQueue.main.async {
                completion(true)
            }
            return
        }

        isFetchingStations = true
        lastFetchWasNetworkError = false
        fetchGeneration += 1
        let activeGen = fetchGeneration

        let group = DispatchGroup()
        let lock = NSLock()
        var indonesiaList: [IPodRadioStation] = []
        var globalList: [IPodRadioStation] = []
        var anyHTTP200 = false

        group.enter()
        fetchStationsPath("/json/stations/bycountrycodeexact/ID?limit=35&order=votes&reverse=true&hidebroken=true", mirrorIdx: 0) { list, ok in
            lock.lock()
            if ok { anyHTTP200 = true }
            indonesiaList = list
            lock.unlock()
            group.leave()
        }

        group.enter()
        fetchStationsPath("/json/stations/topvote/30?hidebroken=true", mirrorIdx: 0) { list, ok in
            lock.lock()
            if ok { anyHTTP200 = true }
            globalList = list
            lock.unlock()
            group.leave()
        }

        group.notify(queue: .main) {
            guard activeGen == self.fetchGeneration else {
                completion(true)
                return
            }
            self.isFetchingStations = false

            var merged: [IPodRadioStation] = []
            var seenKeys = Set<String>()

            func appendUnique(_ source: [IPodRadioStation]) {
                for s in source {
                    let normURL = s.streamURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    guard !normURL.isEmpty,
                          !seenKeys.contains(s.stationuuid),
                          !seenKeys.contains(normURL) else { continue }
                    seenKeys.insert(s.stationuuid)
                    seenKeys.insert(normURL)
                    merged.append(s)
                }
            }

            appendUnique(indonesiaList)
            appendUnique(self.presetStations)
            appendUnique(globalList)

            self.browseStations = merged.isEmpty ? self.presetStations : merged
            self.lastFetchWasNetworkError = !anyHTTP200 && self.savedStations.isEmpty && indonesiaList.isEmpty && globalList.isEmpty
            self.loadArtworksAsync(for: self.savedStations + self.browseStations)
            completion(!self.displayTracks.isEmpty)
        }
    }

    func searchStations(query: String, completion: @escaping (Bool) -> Void) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            completion(false)
            return
        }

        isSearchingCatalog = true
        isFetchingStations = true
        lastFetchWasNetworkError = false
        fetchGeneration += 1
        let activeGen = fetchGeneration

        let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? trimmed
        let path = "/json/stations/search?name=\(encoded)&limit=40&order=votes&reverse=true&hidebroken=true"

        fetchStationsPath(path, mirrorIdx: 0) { [weak self] nameMatches, ok in
            guard let self = self else { return }
            if nameMatches.count >= 6 {
                self.finishSearch(stations: nameMatches, anyHTTP200: ok, activeGen: activeGen, completion: completion)
                return
            }

            let tagPath = "/json/stations/search?tag=\(encoded)&limit=30&order=votes&reverse=true&hidebroken=true"
            self.fetchStationsPath(tagPath, mirrorIdx: 0) { tagMatches, tagOK in
                var merged = nameMatches
                var seen = Set(nameMatches.map { $0.stationuuid })
                for s in tagMatches where !seen.contains(s.stationuuid) {
                    seen.insert(s.stationuuid)
                    merged.append(s)
                }
                self.finishSearch(
                    stations: merged,
                    anyHTTP200: ok || tagOK,
                    activeGen: activeGen,
                    completion: completion
                )
            }
        }
    }

    private func finishSearch(
        stations: [IPodRadioStation],
        anyHTTP200: Bool,
        activeGen: Int,
        completion: @escaping (Bool) -> Void
    ) {
        DispatchQueue.main.async {
            guard activeGen == self.fetchGeneration else {
                completion(!self.searchStationsList.isEmpty)
                return
            }
            self.isFetchingStations = false
            self.searchStationsList = stations
            self.lastFetchWasNetworkError = stations.isEmpty && !anyHTTP200
            self.loadArtworksAsync(for: stations)
            completion(!stations.isEmpty)
        }
    }

    private func fetchStationsPath(
        _ path: String,
        mirrorIdx: Int,
        completion: @escaping ([IPodRadioStation], Bool) -> Void
    ) {
        guard apiMirrors.indices.contains(mirrorIdx),
              let url = URL(string: apiMirrors[mirrorIdx] + path) else {
            completion([], false)
            return
        }

        var req = URLRequest(url: url)
        req.setValue("iPodClassicApp/1.0", forHTTPHeaderField: "User-Agent")

        session.dataTask(with: req) { [weak self] data, response, error in
            guard let self = self else {
                completion([], false)
                return
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if error == nil, (200...299).contains(status), let data = data,
               let rawArray = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                let parsed = self.parseRadioBrowserStations(rawArray)
                completion(parsed, true)
                return
            }

            if mirrorIdx + 1 < self.apiMirrors.count {
                self.fetchStationsPath(path, mirrorIdx: mirrorIdx + 1, completion: completion)
            } else {
                completion([], false)
            }
        }.resume()
    }

    private func parseRadioBrowserStations(_ items: [[String: Any]]) -> [IPodRadioStation] {
        var result: [IPodRadioStation] = []
        var seenURLs = Set<String>()

        for item in items {
            let uuid = (item["stationuuid"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (item["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let resolved = (item["url_resolved"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let fallbackURL = (item["url"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let streamStr = !resolved.isEmpty ? resolved : fallbackURL
            let codec = (item["codec"] as? String ?? "").uppercased()

            guard !uuid.isEmpty,
                  !name.isEmpty,
                  !streamStr.isEmpty,
                  URL(string: streamStr) != nil else { continue }

            // Skip formats AVPlayer cannot decode natively (e.g. OGG/OPUS)
            if codec.contains("OGG") || codec.contains("OPUS") || streamStr.lowercased().hasSuffix(".ogg") {
                continue
            }

            let norm = streamStr.lowercased()
            guard !seenURLs.contains(norm) else { continue }
            seenURLs.insert(norm)

            let country = (item["country"] as? String ?? "Radio").trimmingCharacters(in: .whitespacesAndNewlines)
            let tags = (item["tags"] as? String ?? "Live Radio").trimmingCharacters(in: .whitespacesAndNewlines)
            let favicon = (item["favicon"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

            result.append(IPodRadioStation(
                stationuuid: uuid,
                name: name,
                streamURL: streamStr,
                country: country.isEmpty ? "Live Radio" : country,
                tags: tags.isEmpty ? "Live Radio" : tags,
                faviconURL: favicon
            ))
        }
        return result
    }

    private func loadArtworksAsync(for stations: [IPodRadioStation]) {
        for station in stations {
            let urlStr = station.faviconURL
            guard !urlStr.isEmpty,
                  let url = URL(string: urlStr),
                  artworkByURL[urlStr] == nil,
                  !inFlightArtURLs.contains(urlStr) else { continue }

            inFlightArtURLs.insert(urlStr)
            let trackId = makeTrackId(for: station.stationuuid)

            session.dataTask(with: url) { [weak self] data, _, _ in
                guard let self = self else { return }
                defer {
                    DispatchQueue.main.async {
                        self.inFlightArtURLs.remove(urlStr)
                    }
                }
                guard let data = data, let img = UIImage(data: data), img.size.width >= 16 else { return }
                let formatted = self.squareStationCoverImage(from: img)
                DispatchQueue.main.async {
                    self.artworkByURL[urlStr] = formatted
                    self.onStationArtworkLoaded?(trackId, formatted)
                }
            }.resume()
        }
    }

    private func squareStationCoverImage(from image: UIImage) -> UIImage {
        let size = CGSize(width: 240, height: 240)
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1.0
        fmt.opaque = true
        return UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            UIColor(white: 0.14, alpha: 1.0).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            let ratio = max(size.width / max(image.size.width, 1), size.height / max(image.size.height, 1))
            let drawW = image.size.width * ratio
            let drawH = image.size.height * ratio
            image.draw(in: CGRect(x: (size.width - drawW) / 2.0, y: (size.height - drawH) / 2.0, width: drawW, height: drawH))
        }
    }

    private func makeRadioPlaceholderArtwork(stationName: String, seed: String) -> UIImage? {
        if let cached = placeholderById[seed] {
            return cached
        }
        let size = CGSize(width: 240, height: 240)
        UIGraphicsBeginImageContextWithOptions(size, true, 1.0)
        defer { UIGraphicsEndImageContext() }
        guard let ctx = UIGraphicsGetCurrentContext() else { return nil }

        let palette: [(UIColor, UIColor)] = [
            (UIColor(red: 0.16, green: 0.42, blue: 0.80, alpha: 1.0), UIColor(red: 0.08, green: 0.21, blue: 0.46, alpha: 1.0)),
            (UIColor(red: 0.72, green: 0.24, blue: 0.30, alpha: 1.0), UIColor(red: 0.42, green: 0.10, blue: 0.16, alpha: 1.0)),
            (UIColor(red: 0.15, green: 0.56, blue: 0.48, alpha: 1.0), UIColor(red: 0.06, green: 0.30, blue: 0.28, alpha: 1.0)),
            (UIColor(red: 0.52, green: 0.32, blue: 0.76, alpha: 1.0), UIColor(red: 0.27, green: 0.14, blue: 0.46, alpha: 1.0)),
            (UIColor(red: 0.78, green: 0.46, blue: 0.16, alpha: 1.0), UIColor(red: 0.46, green: 0.24, blue: 0.06, alpha: 1.0))
        ]
        let chosen = palette[abs(seed.hashValue) % palette.count]
        let colors = [chosen.0.cgColor, chosen.1.cgColor] as CFArray
        if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
        }

        // Stylized radio wave rings
        let center = CGPoint(x: size.width / 2.0, y: size.height * 0.43)
        UIColor(white: 1.0, alpha: 0.28).setStroke()
        for r in [CGFloat(36), CGFloat(56), CGFloat(76)] {
            let arcLeft = UIBezierPath(arcCenter: center, radius: r, startAngle: .pi * 0.72, endAngle: .pi * 1.28, clockwise: true)
            arcLeft.lineWidth = 4.5
            arcLeft.lineCapStyle = .round
            arcLeft.stroke()

            let arcRight = UIBezierPath(arcCenter: center, radius: r, startAngle: -.pi * 0.28, endAngle: .pi * 0.28, clockwise: true)
            arcRight.lineWidth = 4.5
            arcRight.lineCapStyle = .round
            arcRight.stroke()
        }

        let dotPath = UIBezierPath(ovalIn: CGRect(x: center.x - 10, y: center.y - 10, width: 20, height: 20))
        UIColor.white.setFill()
        dotPath.fill()

        let trimmed = stationName.trimmingCharacters(in: .whitespacesAndNewlines)
        let badgeText = String(trimmed.prefix(12)).uppercased()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 22, weight: .bold),
            .foregroundColor: UIColor(white: 1.0, alpha: 0.94)
        ]
        let strSize = badgeText.size(withAttributes: attrs)
        badgeText.draw(
            at: CGPoint(x: max(12, (size.width - strSize.width) / 2.0), y: size.height * 0.72),
            withAttributes: attrs
        )

        let img = UIGraphicsGetImageFromCurrentImageContext()
        if let img = img {
            placeholderById[seed] = img
        }
        return img
    }

    private func makeTrackId(for stationuuid: String) -> String {
        return "radio_\(stationuuid)"
    }

    private func stationUUID(fromTrackId trackId: String) -> String {
        if trackId.hasPrefix("radio_") {
            return String(trackId.dropFirst("radio_".count))
        }
        return trackId
    }

    private func makeTrack(from station: IPodRadioStation) -> IPodTrack {
        let trackId = makeTrackId(for: station.stationuuid)
        let cachedArt = artworkByURL[station.faviconURL]
            ?? makeRadioPlaceholderArtwork(stationName: station.name, seed: station.stationuuid)
        return IPodTrack(
            id: trackId,
            title: station.name,
            artist: station.country,
            album: station.tags,
            duration: 0,
            assetURL: URL(string: station.streamURL),
            mediaItem: nil,
            artworkImage: cachedArt
        )
    }

    private func loadSavedStations() -> [IPodRadioStation] {
        guard let data = UserDefaults.standard.data(forKey: savedDefaultsKey),
              let list = try? JSONDecoder().decode([IPodRadioStation].self, from: data) else {
            return []
        }
        return list
    }

    private func persistSavedStations() {
        if let data = try? JSONEncoder().encode(savedStations) {
            UserDefaults.standard.set(data, forKey: savedDefaultsKey)
        }
    }
}
