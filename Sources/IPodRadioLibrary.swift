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

    private init() {
        savedStations = loadSavedStations()
        loadArtworksAsync(for: savedStations)
    }

    var hasSavedStations: Bool {
        return !savedStations.isEmpty
    }

    var displayTracks: [IPodTrack] {
        let stations = isSearchingCatalog ? searchStationsList : savedStations
        return stations.map { makeTrack(from: $0) }
    }

    func isSaved(trackId: String) -> Bool {
        let uuid = stationUUID(fromTrackId: trackId)
        return savedStations.contains(where: { $0.stationuuid == uuid })
    }

    func station(forTrackId trackId: String) -> IPodRadioStation? {
        let uuid = stationUUID(fromTrackId: trackId)
        if let s = savedStations.first(where: { $0.stationuuid == uuid }) { return s }
        return searchStationsList.first(where: { $0.stationuuid == uuid })
    }

    @discardableResult
    func toggleSavedStation(forTrackId trackId: String) -> Bool? {
        guard let station = station(forTrackId: trackId) else { return nil }
        if let existingIdx = savedStations.firstIndex(where: { $0.stationuuid == station.stationuuid }) {
            savedStations.remove(at: existingIdx)
            persistSavedStations()
            return false
        } else {
            savedStations.append(station)
            savedStations = sortSavedStationsAlphabetically(savedStations)
            persistSavedStations()
            loadArtworksAsync(for: [station])
            return true
        }
    }

    @discardableResult
    func restoreMainCatalogAfterSearch() -> Bool {
        isSearchingCatalog = false
        isFetchingStations = false
        searchStationsList = []
        lastFetchWasNetworkError = false
        loadArtworksAsync(for: savedStations)
        return !savedStations.isEmpty
    }

    func refreshSavedStationArtworks() {
        isSearchingCatalog = false
        isFetchingStations = false
        lastFetchWasNetworkError = false
        loadArtworksAsync(for: savedStations)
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
                  let streamURL = URL(string: streamStr) else { continue }

            // Skip tokenized/session-locked Apple Music live radio links that fail in AVPlayer
            let streamHost = streamURL.host?.lowercased() ?? ""
            if streamHost.contains("itsliveradio") && streamHost.hasSuffix("apple.com") {
                continue
            }

            // Skip formats AVPlayer cannot decode natively (e.g. OGG/OPUS)
            if codec.contains("OGG") || codec.contains("OPUS") || streamStr.lowercased().hasSuffix(".ogg") {
                continue
            }

            let norm = streamStr.lowercased()
            guard !seenURLs.contains(norm) else { continue }
            seenURLs.insert(norm)

            let countryRaw = (item["country"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let countryCode = (item["countrycode"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedCountry = normalizedCountryName(country: countryRaw, countryCode: countryCode)
            let tags = (item["tags"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let favicon = (item["favicon"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanedName = cleanStationName(name)

            result.append(IPodRadioStation(
                stationuuid: uuid,
                name: cleanedName,
                streamURL: streamStr,
                country: resolvedCountry,
                tags: tags,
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

        // Stylized radio wave rings (kept symmetric inside ~22px outer inset)
        let center = CGPoint(x: size.width / 2.0, y: 82.0)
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

        let cleanTitle = cleanStationName(stationName)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping

        let sideInset: CGFloat = 20
        let bottomInset: CGFloat = 20
        let textAreaTop: CGFloat = 162
        let maxTextWidth = size.width - (sideInset * 2.0)
        let maxTextHeight = size.height - bottomInset - textAreaTop
        var chosenAttrs: [NSAttributedString.Key: Any] = [:]
        var fittedRect = CGRect.zero

        for candidateSize in [CGFloat(21), CGFloat(19), CGFloat(17), CGFloat(15), CGFloat(13.5)] {
            let font = UIFont.systemFont(ofSize: candidateSize, weight: .bold)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: UIColor(white: 1.0, alpha: 0.96),
                .paragraphStyle: paragraph
            ]
            let bounding = (cleanTitle as NSString).boundingRect(
                with: CGSize(width: maxTextWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attrs,
                context: nil
            )
            chosenAttrs = attrs
            fittedRect = bounding
            if bounding.height <= min(maxTextHeight, font.lineHeight * 2.15) {
                break
            }
        }

        let clampedHeight = min(maxTextHeight, ceil(fittedRect.height))
        let textY = textAreaTop + max(0, (maxTextHeight - clampedHeight) / 2.0)
        let textRect = CGRect(
            x: sideInset,
            y: textY,
            width: maxTextWidth,
            height: clampedHeight
        )
        (cleanTitle as NSString).draw(
            with: textRect,
            options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine],
            attributes: chosenAttrs,
            context: nil
        )

        let img = UIGraphicsGetImageFromCurrentImageContext()
        if let img = img {
            placeholderById[seed] = img
        }
        return img
    }

    private func cleanStationName(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while let range = name.range(
            of: "^(?:\\[?live\\]?\\s*[-–—•:|]\\s*|live\\s+[-–—•:]\\s*)",
            options: [.regularExpression, .caseInsensitive]
        ) {
            name.removeSubrange(range)
            name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return name.isEmpty ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : name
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

    private func normalizedCountryName(country: String, countryCode: String) -> String {
        let trimmedCountry = country.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCode = countryCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let invalidCountries: Set<String> = [
            "", "-", "--", "unknown", "unspecified", "none", "null", "n/a",
            "live radio", "internet", "worldwide", "global", "music", "radio"
        ]
        let lower = trimmedCountry.lowercased()
        let isTechnicalFormat = lower.hasSuffix("kbps")
            || trimmedCountry.range(of: #"^\d+(\.\d+)?$"#, options: .regularExpression) != nil

        if !invalidCountries.contains(lower) && !isTechnicalFormat {
            if trimmedCountry.count == 2 {
                let code = trimmedCountry.uppercased()
                if let localized = Locale(identifier: "en_US").localizedString(forRegionCode: code), !localized.isEmpty {
                    return localized
                }
            }
            return trimmedCountry
        }

        if trimmedCode.count == 2,
           let localized = Locale(identifier: "en_US").localizedString(forRegionCode: trimmedCode),
           !localized.isEmpty {
            return localized
        }
        return "International"
    }

    private func makeTrack(from station: IPodRadioStation) -> IPodTrack {
        let trackId = makeTrackId(for: station.stationuuid)
        let cleanTitle = cleanStationName(station.name)
        let cleanCountry = normalizedCountryName(country: station.country, countryCode: "")
        let cachedArt = artworkByURL[station.faviconURL]
            ?? makeRadioPlaceholderArtwork(stationName: cleanTitle, seed: station.stationuuid)
        return IPodTrack(
            id: trackId,
            title: cleanTitle,
            artist: cleanCountry,
            album: station.tags,
            duration: 0,
            assetURL: URL(string: station.streamURL),
            mediaItem: nil,
            artworkImage: cachedArt
        )
    }

    private func sortSavedStationsAlphabetically(_ list: [IPodRadioStation]) -> [IPodRadioStation] {
        return list.sorted { lhs, rhs in
            let cmp = cleanStationName(lhs.name).localizedCaseInsensitiveCompare(cleanStationName(rhs.name))
            if cmp != .orderedSame {
                return cmp == .orderedAscending
            }
            return lhs.stationuuid < rhs.stationuuid
        }
    }

    private func loadSavedStations() -> [IPodRadioStation] {
        guard let data = UserDefaults.standard.data(forKey: savedDefaultsKey),
              let list = try? JSONDecoder().decode([IPodRadioStation].self, from: data) else {
            return []
        }
        let cleaned = list.map { s in
            let cleanName = cleanStationName(s.name)
            let cleanCountry = normalizedCountryName(country: s.country, countryCode: "")
            return IPodRadioStation(
                stationuuid: s.stationuuid,
                name: cleanName,
                streamURL: s.streamURL,
                country: cleanCountry,
                tags: s.tags,
                faviconURL: s.faviconURL
            )
        }
        return sortSavedStationsAlphabetically(cleaned)
    }

    private func persistSavedStations() {
        if let data = try? JSONEncoder().encode(savedStations) {
            UserDefaults.standard.set(data, forKey: savedDefaultsKey)
        }
    }
}
