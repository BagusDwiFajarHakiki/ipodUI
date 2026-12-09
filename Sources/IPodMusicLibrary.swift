import UIKit
import MediaPlayer
import AVFoundation

struct IPodTrack {
    let id: String
    let title: String
    let artist: String
    let album: String
    let duration: TimeInterval
    let assetURL: URL?
    let mediaItem: MPMediaItem?
    let artworkImage: UIImage?
}

struct IPodPlaylistGroup {
    let id: String
    let name: String
    let tracks: [IPodTrack]
    let nativePlaylist: MPMediaPlaylist?
    let coverImage: UIImage?
}

struct IPodPlaylistColorPreset {
    let name: String
    let hex: String
    let topColor: UIColor
    let bottomColor: UIColor
}

class IPodMusicLibrary {
    static let shared = IPodMusicLibrary()

    static let colorPresets: [IPodPlaylistColorPreset] = [
        IPodPlaylistColorPreset(
            name: "Crimson Red",
            hex: "#D63846",
            topColor: UIColor(red: 0.90, green: 0.28, blue: 0.34, alpha: 1.0),
            bottomColor: UIColor(red: 0.62, green: 0.13, blue: 0.20, alpha: 1.0)
        ),
        IPodPlaylistColorPreset(
            name: "Scarlet Coral",
            hex: "#E85445",
            topColor: UIColor(red: 0.95, green: 0.38, blue: 0.31, alpha: 1.0),
            bottomColor: UIColor(red: 0.72, green: 0.18, blue: 0.15, alpha: 1.0)
        ),
        IPodPlaylistColorPreset(
            name: "Tangerine Orange",
            hex: "#EC7328",
            topColor: UIColor(red: 0.96, green: 0.50, blue: 0.20, alpha: 1.0),
            bottomColor: UIColor(red: 0.74, green: 0.28, blue: 0.08, alpha: 1.0)
        ),
        IPodPlaylistColorPreset(
            name: "Sunset Amber",
            hex: "#E6A022",
            topColor: UIColor(red: 0.96, green: 0.69, blue: 0.18, alpha: 1.0),
            bottomColor: UIColor(red: 0.72, green: 0.42, blue: 0.08, alpha: 1.0)
        ),
        IPodPlaylistColorPreset(
            name: "Honey Gold",
            hex: "#C9AD24",
            topColor: UIColor(red: 0.85, green: 0.74, blue: 0.20, alpha: 1.0),
            bottomColor: UIColor(red: 0.58, green: 0.48, blue: 0.08, alpha: 1.0)
        ),
        IPodPlaylistColorPreset(
            name: "Lime Mint",
            hex: "#58B847",
            topColor: UIColor(red: 0.40, green: 0.78, blue: 0.34, alpha: 1.0),
            bottomColor: UIColor(red: 0.19, green: 0.50, blue: 0.16, alpha: 1.0)
        ),
        IPodPlaylistColorPreset(
            name: "Emerald Green",
            hex: "#23A468",
            topColor: UIColor(red: 0.20, green: 0.76, blue: 0.49, alpha: 1.0),
            bottomColor: UIColor(red: 0.08, green: 0.46, blue: 0.28, alpha: 1.0)
        ),
        IPodPlaylistColorPreset(
            name: "Forest Pine",
            hex: "#1D7F5D",
            topColor: UIColor(red: 0.16, green: 0.58, blue: 0.43, alpha: 1.0),
            bottomColor: UIColor(red: 0.07, green: 0.33, blue: 0.24, alpha: 1.0)
        ),
        IPodPlaylistColorPreset(
            name: "Teal Ocean",
            hex: "#1997A6",
            topColor: UIColor(red: 0.16, green: 0.70, blue: 0.76, alpha: 1.0),
            bottomColor: UIColor(red: 0.07, green: 0.41, blue: 0.48, alpha: 1.0)
        ),
        IPodPlaylistColorPreset(
            name: "Sky Cyan",
            hex: "#24A5E0",
            topColor: UIColor(red: 0.22, green: 0.72, blue: 0.94, alpha: 1.0),
            bottomColor: UIColor(red: 0.09, green: 0.46, blue: 0.70, alpha: 1.0)
        ),
        IPodPlaylistColorPreset(
            name: "Cobalt Blue",
            hex: "#2E6BE6",
            topColor: UIColor(red: 0.26, green: 0.54, blue: 0.95, alpha: 1.0),
            bottomColor: UIColor(red: 0.11, green: 0.31, blue: 0.72, alpha: 1.0)
        ),
        IPodPlaylistColorPreset(
            name: "Deep Indigo",
            hex: "#4A4FE0",
            topColor: UIColor(red: 0.36, green: 0.39, blue: 0.93, alpha: 1.0),
            bottomColor: UIColor(red: 0.19, green: 0.20, blue: 0.66, alpha: 1.0)
        ),
        IPodPlaylistColorPreset(
            name: "Royal Violet",
            hex: "#7D4CE0",
            topColor: UIColor(red: 0.58, green: 0.36, blue: 0.94, alpha: 1.0),
            bottomColor: UIColor(red: 0.35, green: 0.17, blue: 0.68, alpha: 1.0)
        ),
        IPodPlaylistColorPreset(
            name: "Orchid Purple",
            hex: "#A84CE0",
            topColor: UIColor(red: 0.73, green: 0.36, blue: 0.92, alpha: 1.0),
            bottomColor: UIColor(red: 0.46, green: 0.16, blue: 0.66, alpha: 1.0)
        ),
        IPodPlaylistColorPreset(
            name: "Magenta Rose",
            hex: "#D9469B",
            topColor: UIColor(red: 0.90, green: 0.34, blue: 0.66, alpha: 1.0),
            bottomColor: UIColor(red: 0.62, green: 0.14, blue: 0.42, alpha: 1.0)
        ),
        IPodPlaylistColorPreset(
            name: "Blush Pink",
            hex: "#E66489",
            topColor: UIColor(red: 0.95, green: 0.47, blue: 0.60, alpha: 1.0),
            bottomColor: UIColor(red: 0.70, green: 0.22, blue: 0.36, alpha: 1.0)
        ),
        IPodPlaylistColorPreset(
            name: "Bronze Espresso",
            hex: "#8F5F42",
            topColor: UIColor(red: 0.64, green: 0.44, blue: 0.32, alpha: 1.0),
            bottomColor: UIColor(red: 0.38, green: 0.24, blue: 0.16, alpha: 1.0)
        ),
        IPodPlaylistColorPreset(
            name: "Silver Mist",
            hex: "#8E96A4",
            topColor: UIColor(red: 0.66, green: 0.69, blue: 0.75, alpha: 1.0),
            bottomColor: UIColor(red: 0.42, green: 0.45, blue: 0.51, alpha: 1.0)
        ),
        IPodPlaylistColorPreset(
            name: "Graphite Slate",
            hex: "#4A5260",
            topColor: UIColor(red: 0.38, green: 0.42, blue: 0.49, alpha: 1.0),
            bottomColor: UIColor(red: 0.20, green: 0.23, blue: 0.28, alpha: 1.0)
        ),
        IPodPlaylistColorPreset(
            name: "Midnight Onyx",
            hex: "#282C36",
            topColor: UIColor(red: 0.24, green: 0.26, blue: 0.32, alpha: 1.0),
            bottomColor: UIColor(red: 0.11, green: 0.12, blue: 0.16, alpha: 1.0)
        )
    ]

    var onLibraryUpdated: (() -> Void)?

    private(set) var allTracks: [IPodTrack] = []
    private(set) var playlists: [IPodPlaylistGroup] = []
    private let reloadQueue = DispatchQueue(label: "com.local.ipod.musiclibrary", qos: .userInitiated)
    private var isObservingChanges = false

    private struct StoredCustomPlaylist: Codable {
        let id: String
        var name: String
        var trackIds: [String]
    }

    private struct StoredPlaylistCover: Codable {
        var colorHex: String?
        var imageFilename: String?
    }

    private let customPlaylistsDefaultsKey = "ipod_custom_playlists_v1"
    private let addedTracksDefaultsKey = "ipod_playlist_added_tracks_v1"
    private let removedTracksDefaultsKey = "ipod_playlist_removed_tracks_v1"
    private let deletedNativePlaylistsDefaultsKey = "ipod_deleted_native_playlists_v1"
    private let renamedNativePlaylistsDefaultsKey = "ipod_renamed_native_playlists_v1"
    private let playlistCoversDefaultsKey = "ipod_playlist_covers_v1"
    private var renderedCoverCache: [String: UIImage] = [:]

    private init() {}

    func requestAccessAndLoad(completion: @escaping () -> Void) {
        MPMediaLibrary.requestAuthorization { [weak self] _ in
            self?.reloadAllSources()
            self?.startObservingLibraryChangesIfNeeded()
            DispatchQueue.main.async {
                completion()
            }
        }
    }

    private func startObservingLibraryChangesIfNeeded() {
        DispatchQueue.main.async {
            guard !self.isObservingChanges else { return }
            self.isObservingChanges = true
            if MPMediaLibrary.authorizationStatus() == .authorized {
                MPMediaLibrary.default().beginGeneratingLibraryChangeNotifications()
            }
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(self.handleExternalLibraryChange),
                name: .MPMediaLibraryDidChange,
                object: nil
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(self.handleExternalLibraryChange),
                name: UIApplication.willEnterForegroundNotification,
                object: nil
            )
        }
    }

    @objc private func handleExternalLibraryChange() {
        reloadQueue.async { [weak self] in
            guard let self = self else { return }
            let snapshot = self.buildLibrarySnapshot()
            DispatchQueue.main.async {
                let oldTrackIds = self.allTracks.map { $0.id }
                let newTrackIds = snapshot.tracks.map { $0.id }
                let oldPlaylistSig = self.playlists.map { "\($0.id):\($0.name):\($0.tracks.map { $0.id }.joined(separator: ","))" }
                let newPlaylistSig = snapshot.playlists.map { "\($0.id):\($0.name):\($0.tracks.map { $0.id }.joined(separator: ","))" }

                guard oldTrackIds != newTrackIds || oldPlaylistSig != newPlaylistSig else { return }
                self.allTracks = snapshot.tracks
                self.playlists = snapshot.playlists
                self.onLibraryUpdated?()
            }
        }
    }

    func reloadAllSources() {
        let snapshot = buildLibrarySnapshot()
        self.allTracks = snapshot.tracks
        self.playlists = snapshot.playlists
    }

    private func buildLibrarySnapshot() -> (tracks: [IPodTrack], playlists: [IPodPlaylistGroup]) {
        var collectedTracks: [IPodTrack] = []
        var nativeGroups: [(id: String, name: String, tracks: [IPodTrack], native: MPMediaPlaylist)] = []

        if MPMediaLibrary.authorizationStatus() == .authorized {
            let songsQuery = MPMediaQuery.songs()
            if let items = songsQuery.items {
                for item in items where item.assetURL != nil {
                    collectedTracks.append(makeTrack(from: item))
                }
            }

            let playlistsQuery = MPMediaQuery.playlists()
            if let collections = playlistsQuery.collections {
                for collection in collections {
                    guard let mediaPlaylist = collection as? MPMediaPlaylist else { continue }
                    let plName = mediaPlaylist.name ?? "Playlist"
                    let plTracks = mediaPlaylist.items.filter { $0.assetURL != nil }.map { makeTrack(from: $0) }
                    nativeGroups.append((
                        id: "native_\(mediaPlaylist.persistentID)",
                        name: plName,
                        tracks: plTracks,
                        native: mediaPlaylist
                    ))
                }
            }
        }

        let localTracks = scanDocumentsFolder()
        if !localTracks.isEmpty {
            collectedTracks.append(contentsOf: localTracks)
        }

        let sortedAllTracks = sortTracksAlphabetically(collectedTracks)
        let trackById = Dictionary(sortedAllTracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let addedMap = loadStringListMap(forKey: addedTracksDefaultsKey)
        let removedMap = loadStringListMap(forKey: removedTracksDefaultsKey)
        let deletedNativeIds = Set(UserDefaults.standard.stringArray(forKey: deletedNativePlaylistsDefaultsKey) ?? [])
        let renamedNativeMap = UserDefaults.standard.dictionary(forKey: renamedNativePlaylistsDefaultsKey) as? [String: String] ?? [:]
        let customPlaylists = loadCustomPlaylists()
        let coversMap = loadCoversMap()

        var playlistGroups: [IPodPlaylistGroup] = []

        // Custom iPod playlists appear first so newly created playlists are easy to access
        for custom in customPlaylists {
            var resolvedTracks: [IPodTrack] = []
            var seenIds = Set<String>()
            for tid in custom.trackIds {
                guard !seenIds.contains(tid), let t = trackById[tid] else { continue }
                seenIds.insert(tid)
                resolvedTracks.append(t)
            }
            let cover = resolveCoverImage(playlistId: custom.id, name: custom.name, tracks: resolvedTracks, coverMeta: coversMap[custom.id])
            playlistGroups.append(IPodPlaylistGroup(
                id: custom.id,
                name: custom.name,
                tracks: resolvedTracks,
                nativePlaylist: nil,
                coverImage: cover
            ))
        }

        for nativeGroup in nativeGroups where !deletedNativeIds.contains(nativeGroup.id) {
            let effectiveName = renamedNativeMap[nativeGroup.id] ?? nativeGroup.name
            let removedIds = Set(removedMap[nativeGroup.id] ?? [])
            var mergedTracks = nativeGroup.tracks.filter { !removedIds.contains($0.id) }
            var seenIds = Set(mergedTracks.map { $0.id })
            for addedId in (addedMap[nativeGroup.id] ?? []) {
                guard !removedIds.contains(addedId), !seenIds.contains(addedId), let t = trackById[addedId] else { continue }
                seenIds.insert(addedId)
                mergedTracks.append(t)
            }
            let cover = resolveCoverImage(playlistId: nativeGroup.id, name: effectiveName, tracks: mergedTracks, coverMeta: coversMap[nativeGroup.id])
            playlistGroups.append(IPodPlaylistGroup(
                id: nativeGroup.id,
                name: effectiveName,
                tracks: mergedTracks,
                nativePlaylist: nativeGroup.native,
                coverImage: cover
            ))
        }

        return (sortedAllTracks, playlistGroups)
    }

    private func sortTracksAlphabetically(_ tracks: [IPodTrack]) -> [IPodTrack] {
        return tracks.sorted { lhs, rhs in
            let titleOrder = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
            if titleOrder != .orderedSame {
                return titleOrder == .orderedAscending
            }
            let artistOrder = lhs.artist.localizedCaseInsensitiveCompare(rhs.artist)
            if artistOrder != .orderedSame {
                return artistOrder == .orderedAscending
            }
            return lhs.id < rhs.id
        }
    }

    // Membuat playlist baru di library iPod lokal
    func createPlaylist(name: String, completion: @escaping (IPodPlaylistGroup?) -> Void) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "iPod Playlist" : trimmed
        let newId = "custom_\(UUID().uuidString)"

        var existing = loadCustomPlaylists()
        existing.insert(StoredCustomPlaylist(id: newId, name: finalName, trackIds: []), at: 0)
        saveCustomPlaylists(existing)

        let presetIdx = abs(finalName.hashValue) % Self.colorPresets.count
        let coverMeta = StoredPlaylistCover(colorHex: Self.colorPresets[presetIdx].hex, imageFilename: nil)
        var covers = loadCoversMap()
        covers[newId] = coverMeta
        saveCoversMap(covers)
        renderedCoverCache.removeValue(forKey: newId)

        let cover = resolveCoverImage(playlistId: newId, name: finalName, tracks: [], coverMeta: coverMeta)
        let created = IPodPlaylistGroup(
            id: newId,
            name: finalName,
            tracks: [],
            nativePlaylist: nil,
            coverImage: cover
        )
        playlists.insert(created, at: 0)

        DispatchQueue.main.async {
            completion(created)
        }
    }

    func playlist(withId id: String) -> IPodPlaylistGroup? {
        return playlists.first(where: { $0.id == id })
    }

    func isTrack(_ trackId: String, inPlaylistId playlistId: String) -> Bool {
        guard let group = playlist(withId: playlistId) else { return false }
        return group.tracks.contains(where: { $0.id == trackId })
    }

    @discardableResult
    func toggleTrack(_ track: IPodTrack, inPlaylistId playlistId: String) -> Bool {
        var custom = loadCustomPlaylists()
        let nowSelected: Bool

        if let cIdx = custom.firstIndex(where: { $0.id == playlistId }) {
            if let tIdx = custom[cIdx].trackIds.firstIndex(of: track.id) {
                custom[cIdx].trackIds.remove(at: tIdx)
                nowSelected = false
            } else {
                custom[cIdx].trackIds.append(track.id)
                nowSelected = true
            }
            saveCustomPlaylists(custom)
        } else {
            var addedMap = loadStringListMap(forKey: addedTracksDefaultsKey)
            var removedMap = loadStringListMap(forKey: removedTracksDefaultsKey)
            let currentlyIncluded = isTrack(track.id, inPlaylistId: playlistId)

            if currentlyIncluded {
                addedMap[playlistId]?.removeAll(where: { $0 == track.id })
                var removed = removedMap[playlistId] ?? []
                if !removed.contains(track.id) {
                    removed.append(track.id)
                }
                removedMap[playlistId] = removed
                nowSelected = false
            } else {
                removedMap[playlistId]?.removeAll(where: { $0 == track.id })
                var added = addedMap[playlistId] ?? []
                if !added.contains(track.id) {
                    added.append(track.id)
                }
                addedMap[playlistId] = added
                if let native = playlist(withId: playlistId)?.nativePlaylist, let item = track.mediaItem {
                    DispatchQueue.global(qos: .utility).async {
                        native.add([item]) { _ in }
                    }
                }
                nowSelected = true
            }

            saveStringListMap(addedMap, forKey: addedTracksDefaultsKey)
            saveStringListMap(removedMap, forKey: removedTracksDefaultsKey)
        }

        // Fast in-memory update to keep checkbox feedback instantaneous
        if let pIdx = playlists.firstIndex(where: { $0.id == playlistId }) {
            let old = playlists[pIdx]
            var updatedTracks = old.tracks
            if nowSelected {
                if !updatedTracks.contains(where: { $0.id == track.id }) {
                    updatedTracks.append(track)
                }
            } else {
                updatedTracks.removeAll(where: { $0.id == track.id })
            }
            let coversMap = loadCoversMap()
            let updatedCover = resolveCoverImage(
                playlistId: old.id,
                name: old.name,
                tracks: updatedTracks,
                coverMeta: coversMap[old.id]
            )
            playlists[pIdx] = IPodPlaylistGroup(
                id: old.id,
                name: old.name,
                tracks: updatedTracks,
                nativePlaylist: old.nativePlaylist,
                coverImage: updatedCover
            )
        }

        return nowSelected
    }

    @discardableResult
    func deletePlaylist(id playlistId: String) -> Bool {
        guard let pIdx = playlists.firstIndex(where: { $0.id == playlistId }) else { return false }

        var custom = loadCustomPlaylists()
        if let cIdx = custom.firstIndex(where: { $0.id == playlistId }) {
            custom.remove(at: cIdx)
            saveCustomPlaylists(custom)
        } else {
            var deleted = UserDefaults.standard.stringArray(forKey: deletedNativePlaylistsDefaultsKey) ?? []
            if !deleted.contains(playlistId) {
                deleted.append(playlistId)
                UserDefaults.standard.set(deleted, forKey: deletedNativePlaylistsDefaultsKey)
            }
        }

        var covers = loadCoversMap()
        if let oldFile = covers[playlistId]?.imageFilename {
            try? FileManager.default.removeItem(at: playlistCoverDirectory().appendingPathComponent(oldFile))
        }
        covers.removeValue(forKey: playlistId)
        saveCoversMap(covers)
        renderedCoverCache.removeValue(forKey: playlistId)

        playlists.remove(at: pIdx)
        onLibraryUpdated?()
        return true
    }

    @discardableResult
    func renamePlaylist(id playlistId: String, to newName: String) -> IPodPlaylistGroup? {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let pIdx = playlists.firstIndex(where: { $0.id == playlistId }) else { return nil }

        var custom = loadCustomPlaylists()
        if let cIdx = custom.firstIndex(where: { $0.id == playlistId }) {
            custom[cIdx].name = trimmed
            saveCustomPlaylists(custom)
        } else {
            var renamed = UserDefaults.standard.dictionary(forKey: renamedNativePlaylistsDefaultsKey) as? [String: String] ?? [:]
            renamed[playlistId] = trimmed
            UserDefaults.standard.set(renamed, forKey: renamedNativePlaylistsDefaultsKey)
        }

        let cachePrefix = "\(playlistId)_"
        for key in renderedCoverCache.keys where key.hasPrefix(cachePrefix) {
            renderedCoverCache.removeValue(forKey: key)
        }

        let old = playlists[pIdx]
        let covers = loadCoversMap()
        let updatedCover = resolveCoverImage(
            playlistId: old.id,
            name: trimmed,
            tracks: old.tracks,
            coverMeta: covers[old.id]
        )
        let updatedGroup = IPodPlaylistGroup(
            id: old.id,
            name: trimmed,
            tracks: old.tracks,
            nativePlaylist: old.nativePlaylist,
            coverImage: updatedCover
        )
        playlists[pIdx] = updatedGroup
        return updatedGroup
    }

    @discardableResult
    func setPlaylistCoverColor(playlistId: String, preset: IPodPlaylistColorPreset) -> UIImage? {
        var covers = loadCoversMap()
        if let oldFile = covers[playlistId]?.imageFilename {
            try? FileManager.default.removeItem(at: playlistCoverDirectory().appendingPathComponent(oldFile))
        }
        let meta = StoredPlaylistCover(colorHex: preset.hex, imageFilename: nil)
        covers[playlistId] = meta
        saveCoversMap(covers)
        renderedCoverCache.removeValue(forKey: playlistId)

        var resolvedCover: UIImage?
        if let pIdx = playlists.firstIndex(where: { $0.id == playlistId }) {
            let old = playlists[pIdx]
            resolvedCover = resolveCoverImage(
                playlistId: old.id,
                name: old.name,
                tracks: old.tracks,
                coverMeta: meta
            )
            playlists[pIdx] = IPodPlaylistGroup(
                id: old.id,
                name: old.name,
                tracks: old.tracks,
                nativePlaylist: old.nativePlaylist,
                coverImage: resolvedCover
            )
        }
        return resolvedCover
    }

    @discardableResult
    func setPlaylistCoverImage(playlistId: String, image: UIImage) -> UIImage? {
        let normalized = squareCroppedCoverImage(from: image, targetSize: CGSize(width: 480, height: 480))
        guard let jpegData = normalized.jpegData(compressionQuality: 0.88) else { return nil }

        let dir = playlistCoverDirectory()
        let filename = "\(playlistId.replacingOccurrences(of: "/", with: "_"))_\(Int(Date().timeIntervalSince1970)).jpg"
        let destURL = dir.appendingPathComponent(filename)

        var covers = loadCoversMap()
        if let oldFile = covers[playlistId]?.imageFilename {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(oldFile))
        }

        do {
            try jpegData.write(to: destURL, options: .atomic)
        } catch {
            return nil
        }

        covers[playlistId] = StoredPlaylistCover(colorHex: nil, imageFilename: filename)
        saveCoversMap(covers)
        renderedCoverCache[playlistId] = normalized

        if let pIdx = playlists.firstIndex(where: { $0.id == playlistId }) {
            let old = playlists[pIdx]
            playlists[pIdx] = IPodPlaylistGroup(
                id: old.id,
                name: old.name,
                tracks: old.tracks,
                nativePlaylist: old.nativePlaylist,
                coverImage: normalized
            )
        }
        return normalized
    }

    private func resolveCoverImage(
        playlistId: String,
        name: String,
        tracks: [IPodTrack],
        coverMeta: StoredPlaylistCover?
    ) -> UIImage? {
        if let filename = coverMeta?.imageFilename {
            let url = playlistCoverDirectory().appendingPathComponent(filename)
            if let data = try? Data(contentsOf: url), let img = UIImage(data: data) {
                return img
            }
        }
        if let hex = coverMeta?.colorHex,
           let preset = Self.colorPresets.first(where: { $0.hex == hex }) {
            let cacheKey = "\(playlistId)_\(hex)"
            if let cached = renderedCoverCache[cacheKey] {
                return cached
            }
            let rendered = makeColoredPlaylistCoverImage(name: name, top: preset.topColor, bottom: preset.bottomColor)
            if let rendered = rendered {
                renderedCoverCache[cacheKey] = rendered
            }
            return rendered
        }
        if let trackArt = tracks.compactMap({ $0.artworkImage }).first {
            return trackArt
        }
        let fallbackPreset = Self.colorPresets[abs(name.hashValue) % Self.colorPresets.count]
        let fallbackKey = "\(playlistId)_default_\(fallbackPreset.hex)"
        if let cached = renderedCoverCache[fallbackKey] {
            return cached
        }
        let rendered = makeColoredPlaylistCoverImage(name: name, top: fallbackPreset.topColor, bottom: fallbackPreset.bottomColor)
        if let rendered = rendered {
            renderedCoverCache[fallbackKey] = rendered
        }
        return rendered
    }

    private func makeColoredPlaylistCoverImage(name: String, top: UIColor, bottom: UIColor) -> UIImage? {
        let size = CGSize(width: 240, height: 240)
        UIGraphicsBeginImageContextWithOptions(size, true, 1.0)
        defer { UIGraphicsEndImageContext() }
        guard let ctx = UIGraphicsGetCurrentContext() else { return nil }

        let colors = [top.cgColor, bottom.cgColor] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
        } else {
            top.setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
        }

        // Subtle inner highlight disc behind emblem
        ctx.setFillColor(UIColor(white: 1.0, alpha: 0.14).cgColor)
        ctx.fillEllipse(in: CGRect(x: 62, y: 62, width: 116, height: 116))

        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let symbol = trimmed.isEmpty ? "♫" : String(trimmed.prefix(1)).uppercased()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 66, weight: .bold),
            .foregroundColor: UIColor.white.withAlphaComponent(0.95)
        ]
        let strSize = symbol.size(withAttributes: attrs)
        symbol.draw(
            at: CGPoint(x: (size.width - strSize.width) / 2.0, y: (size.height - strSize.height) / 2.0),
            withAttributes: attrs
        )

        return UIGraphicsGetImageFromCurrentImageContext()
    }

    private func squareCroppedCoverImage(from image: UIImage, targetSize: CGSize) -> UIImage {
        let rendererFormat = UIGraphicsImageRendererFormat()
        rendererFormat.scale = 1.0
        rendererFormat.opaque = true
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: rendererFormat)
        return renderer.image { _ in
            let aspectW = targetSize.width / max(image.size.width, 1)
            let aspectH = targetSize.height / max(image.size.height, 1)
            let scale = max(aspectW, aspectH)
            let drawW = image.size.width * scale
            let drawH = image.size.height * scale
            let drawX = (targetSize.width - drawW) / 2.0
            let drawY = (targetSize.height - drawH) / 2.0
            image.draw(in: CGRect(x: drawX, y: drawY, width: drawW, height: drawH))
        }
    }

    private func playlistCoverDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("PlaylistCovers", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private func loadCustomPlaylists() -> [StoredCustomPlaylist] {
        guard let data = UserDefaults.standard.data(forKey: customPlaylistsDefaultsKey),
              let list = try? JSONDecoder().decode([StoredCustomPlaylist].self, from: data) else {
            return []
        }
        return list
    }

    private func saveCustomPlaylists(_ list: [StoredCustomPlaylist]) {
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: customPlaylistsDefaultsKey)
        }
    }

    private func loadStringListMap(forKey key: String) -> [String: [String]] {
        return UserDefaults.standard.dictionary(forKey: key) as? [String: [String]] ?? [:]
    }

    private func saveStringListMap(_ map: [String: [String]], forKey key: String) {
        UserDefaults.standard.set(map, forKey: key)
    }

    private func loadCoversMap() -> [String: StoredPlaylistCover] {
        guard let data = UserDefaults.standard.data(forKey: playlistCoversDefaultsKey),
              let map = try? JSONDecoder().decode([String: StoredPlaylistCover].self, from: data) else {
            return [:]
        }
        return map
    }

    private func saveCoversMap(_ map: [String: StoredPlaylistCover]) {
        if let data = try? JSONEncoder().encode(map) {
            UserDefaults.standard.set(data, forKey: playlistCoversDefaultsKey)
        }
    }

    private func makeTrack(from item: MPMediaItem) -> IPodTrack {
        let title = item.title ?? "Unknown Track"
        let artist = item.artist ?? "Unknown Artist"
        let album = item.albumTitle ?? "Unknown Album"
        let art = item.artwork?.image(at: CGSize(width: 300, height: 300))
        return IPodTrack(
            id: "\(item.persistentID)",
            title: title,
            artist: artist,
            album: album,
            duration: item.playbackDuration,
            assetURL: item.assetURL,
            mediaItem: item,
            artworkImage: art
        )
    }

    private func scanDocumentsFolder() -> [IPodTrack] {
        let docsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        guard let files = try? FileManager.default.contentsOfDirectory(at: docsURL, includingPropertiesForKeys: nil) else {
            return []
        }

        let allowedExts: Set<String> = ["mp3", "m4a", "aac", "wav", "flac"]
        var result: [IPodTrack] = []

        for fileURL in files where allowedExts.contains(fileURL.pathExtension.lowercased()) {
            let asset = AVURLAsset(url: fileURL)
            let durationSec = CMTimeGetSeconds(asset.duration)
            var title = fileURL.deletingPathExtension().lastPathComponent
            var artist = "Local Audio"
            var album = "Documents"
            var artwork: UIImage? = nil

            for meta in asset.commonMetadata {
                if meta.commonKey == .commonKeyTitle, let val = meta.stringValue, !val.isEmpty {
                    title = val
                } else if meta.commonKey == .commonKeyArtist, let val = meta.stringValue, !val.isEmpty {
                    artist = val
                } else if meta.commonKey == .commonKeyAlbumName, let val = meta.stringValue, !val.isEmpty {
                    album = val
                } else if meta.commonKey == .commonKeyArtwork, let data = meta.dataValue, let img = UIImage(data: data) {
                    artwork = img
                }
            }

            result.append(IPodTrack(
                id: fileURL.lastPathComponent,
                title: title,
                artist: artist,
                album: album,
                duration: durationSec.isFinite ? durationSec : 0,
                assetURL: fileURL,
                mediaItem: nil,
                artworkImage: artwork
            ))
        }
        return sortTracksAlphabetically(result)
    }
}
