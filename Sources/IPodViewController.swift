import UIKit
import AVFoundation
import MediaPlayer

enum IPodMenuNode {
    case root
    case music
    case playlists
    case playlistTracks(IPodPlaylistGroup)
    case allSongs
    case streamingSongs(pageIndex: Int)
    case settings
}

class IPodViewController: UIViewController, ClickWheelDelegate {
    private let bodyGradient = CAGradientLayer()
    private let ambientGlowImageView = UIImageView()
    private let mirrorContainerView = UIView()
    private let mirrorReflectionImageView = UIImageView()
    private let mirrorMaskView = UIImageView()
    private let screenView = IPodScreenView()
    private let clickWheel = ClickWheelView()

    private var menuStack: [(node: IPodMenuNode, selectedIndex: Int)] = [(.root, 0)]
    private var isNowPlayingActive = false
    private var nowPlayingBarMode: IPodNowPlayingBarMode = .duration
    private var activeStreamingSearchQuery: String?
    private var sleepSetMinutes: Int = 0
    private var sleepElapsedSeconds: Int = 0
    private var isSleepTimerActive: Bool = false
    private var isWheelTimerMode: Bool = false
    private var barModeBeforeWheelTimer: IPodNowPlayingBarMode = .duration
    private var sleepCountdownTimer: Timer?
    private var sleepFadeTimer: Timer?
    private var sleepVolumeScale: Float = 1.0
    private var isPlaylistsMenuEnabled: Bool = true
    private var isAmbientGlowEnabled: Bool = true
    private var currentGlowColor = UIColor(red: 0.25, green: 0.52, blue: 0.92, alpha: 1.0)
    private var playingTrackArtwork: UIImage?
    private var lastGlowSize: CGSize = .zero
    private var lastMirrorSize: CGSize = .zero
    private var hasStartedLaunchBoot = false
    private var hasFinishedLaunchBoot = false

    private var player: AVPlayer?
    private var playbackTimer: Timer?
    private var endObserver: Any?
    private var stallObserver: Any?
    private var failedEndObserver: Any?
    private var itemStatusObserver: NSKeyValueObservation?
    private var currentQueue: [IPodTrack] = []
    private var currentTrackIndex: Int = 0
    private var isPlaying = false
    private var isShuffleActive = false
    private var isFetchingMoreRecommendations = false
    private var pendingPlayNextAfterRecommendations = false

    // Stream Watchdog Tweak state
    private var lastObservedElapsed: TimeInterval = -1
    private var stuckTicks: Int = 0
    private var startupStuckTicks: Int = 0
    private var watchdogRecoveriesForCurrentTrack: Int = 0
    private var currentStreamFallbacks: [(url: URL, userAgent: String)] = []
    private var didTryAndroidFallbackForCurrentTrack = false
    private var pendingWheelSeekTarget: TimeInterval?
    private var committingWheelSeekTarget: TimeInterval?
    private var committingWheelSeekDeadline: TimeInterval = 0

    override var prefersStatusBarHidden: Bool {
        return true
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        isPlaylistsMenuEnabled = UserDefaults.standard.object(forKey: "ipod_playlists_enabled") as? Bool ?? true
        isAmbientGlowEnabled = UserDefaults.standard.object(forKey: "ipod_ambient_glow_enabled") as? Bool ?? true
        screenView.theme = IPodColorTheme.from(storageKey: UserDefaults.standard.string(forKey: "ipod_color_theme"))
        setupBodyAndLayout()
        applyThemeToBodyAndWheel()
        setupAudioSession()
        setupRemoteCommands()

        clickWheel.delegate = self

        screenView.onActiveCoverImageChanged = { [weak self] image in
            self?.updateAmbientGlow(from: image)
        }

        screenView.onDownloadButtonTapped = { [weak self] in
            self?.handleNowPlayingDownloadAction()
        }

        screenView.onNowPlayingArtworkLongPressed = { [weak self] in
            guard let self = self,
                  self.isNowPlayingActive,
                  self.currentQueue.indices.contains(self.currentTrackIndex) else { return }
            self.handleArtworkDeleteRequest(for: self.currentQueue[self.currentTrackIndex])
        }

        screenView.onCoverFlowArtworkLongPressed = { [weak self] track in
            self?.handleArtworkDeleteRequest(for: track)
        }

        IPodStreamingLibrary.shared.onDownloadStateChanged = { [weak self] videoId, state in
            guard let self = self,
                  self.currentQueue.indices.contains(self.currentTrackIndex) else { return }
            let track = self.currentQueue[self.currentTrackIndex]
            guard track.id.hasPrefix("innertube_"),
                  IPodStreamingLibrary.shared.videoId(for: track) == videoId else { return }
            self.screenView.updateNowPlayingDownloadState(state, isStreamingTrack: true)
        }

        IPodStreamingLibrary.shared.onDownloadCompleted = { [weak self] _, success, errorMessage in
            guard let self = self else { return }
            if success {
                self.screenView.showStatusBanner("Tersimpan ke Music")
            } else {
                let reason = errorMessage ?? "Coba lagi"
                self.screenView.showStatusBanner("Gagal download: \(reason)")
            }
        }

        IPodStreamingLibrary.shared.onTrackArtworkLoaded = { [weak self] trackId, image in
            guard let self = self else { return }
            self.screenView.updateCoverTrackArtwork(trackId: trackId, image: image)
            let loadedVid = IPodStreamingLibrary.shared.videoId(forTrackId: trackId)
            for qIdx in self.currentQueue.indices {
                let old = self.currentQueue[qIdx]
                let matchesId = (old.id == trackId)
                let matchesVid = (loadedVid != nil && IPodStreamingLibrary.shared.videoId(for: old) == loadedVid)
                guard matchesId || matchesVid else { continue }
                let updated = IPodTrack(
                    id: old.id,
                    title: old.title,
                    artist: old.artist,
                    album: old.album,
                    duration: old.duration,
                    assetURL: old.assetURL,
                    mediaItem: old.mediaItem,
                    artworkImage: image
                )
                self.currentQueue[qIdx] = updated
                if qIdx == self.currentTrackIndex {
                    self.playingTrackArtwork = image
                    self.updateAmbientGlow(from: image)
                    if self.isNowPlayingActive {
                        self.screenView.updateNowPlayingArtwork(image)
                    }
                    let elapsed = self.player.map { CMTimeGetSeconds($0.currentTime()) } ?? 0
                    self.updateNowPlayingInfo(track: updated, elapsed: elapsed.isFinite ? elapsed : 0)
                }
            }
        }

        renderTopMenu(restoreIndex: 0)

        IPodMusicLibrary.shared.onLibraryUpdated = { [weak self] in
            self?.handleMusicLibraryUpdated()
        }

        IPodMusicLibrary.shared.requestAccessAndLoad { [weak self] in
            guard let self = self, !self.isNowPlayingActive, let top = self.menuStack.last else { return }
            switch top.node {
            case .allSongs, .playlists, .playlistTracks:
                let preservedIdx = self.screenView.selectedIndex
                self.renderTopMenu(restoreIndex: preservedIdx)
            default:
                break
            }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !hasStartedLaunchBoot else { return }
        hasStartedLaunchBoot = true
        hasFinishedLaunchBoot = true

        UIView.animate(withDuration: 0.42, delay: 0.04, options: [.curveEaseOut, .allowUserInteraction]) {
            self.applyGlowColors(self.currentGlowColor)
        }
        screenView.playLaunchBootAnimation()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        UIApplication.shared.isIdleTimerDisabled = false
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        bodyGradient.frame = view.bounds

        let glowSize = ambientGlowImageView.bounds.size
        let screenFrameInGlow = screenView.convert(screenView.bounds, to: ambientGlowImageView)
        let wheelFrameInGlow = clickWheel.convert(clickWheel.bounds, to: ambientGlowImageView)
        if glowSize.width > 0, glowSize.height > 0,
           screenFrameInGlow.width > 0, wheelFrameInGlow.width > 0,
           glowSize != lastGlowSize {
            lastGlowSize = glowSize
            ambientGlowImageView.image = makeSmoothLcdAmbientImage(
                canvasSize: glowSize,
                lcdRect: screenFrameInGlow
            )
        }

        let mirrorSize = mirrorContainerView.bounds.size
        if mirrorSize.width > 0, mirrorSize.height > 0, mirrorSize != lastMirrorSize {
            lastMirrorSize = mirrorSize
            mirrorMaskView.frame = mirrorContainerView.bounds
            mirrorMaskView.image = makeMirrorFadeMaskImage(size: mirrorSize)
        }
    }

    private func setupBodyAndLayout() {
        view.layer.insertSublayer(bodyGradient, at: 0)

        ambientGlowImageView.contentMode = .scaleToFill
        ambientGlowImageView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(ambientGlowImageView)

        mirrorContainerView.clipsToBounds = true
        mirrorContainerView.isUserInteractionEnabled = false
        mirrorContainerView.translatesAutoresizingMaskIntoConstraints = false
        mirrorContainerView.mask = mirrorMaskView
        view.addSubview(mirrorContainerView)

        mirrorReflectionImageView.contentMode = .scaleAspectFill
        mirrorReflectionImageView.clipsToBounds = true
        mirrorReflectionImageView.alpha = 0.36
        mirrorReflectionImageView.transform = CGAffineTransform(scaleX: 1.0, y: -1.0)
        mirrorReflectionImageView.translatesAutoresizingMaskIntoConstraints = false
        mirrorContainerView.addSubview(mirrorReflectionImageView)

        screenView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(screenView)

        clickWheel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(clickWheel)

        NSLayoutConstraint.activate([
            screenView.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            screenView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            screenView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            screenView.heightAnchor.constraint(equalTo: screenView.widthAnchor, multiplier: 0.80),

            ambientGlowImageView.topAnchor.constraint(equalTo: view.topAnchor),
            ambientGlowImageView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ambientGlowImageView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            ambientGlowImageView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            mirrorContainerView.topAnchor.constraint(equalTo: screenView.bottomAnchor, constant: -10),
            mirrorContainerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            mirrorContainerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            mirrorContainerView.bottomAnchor.constraint(equalTo: clickWheel.centerYAnchor, constant: 14),

            mirrorReflectionImageView.topAnchor.constraint(equalTo: mirrorContainerView.topAnchor),
            mirrorReflectionImageView.leadingAnchor.constraint(equalTo: mirrorContainerView.leadingAnchor),
            mirrorReflectionImageView.trailingAnchor.constraint(equalTo: mirrorContainerView.trailingAnchor),
            mirrorReflectionImageView.heightAnchor.constraint(equalTo: mirrorContainerView.widthAnchor),

            clickWheel.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -50),
            clickWheel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            clickWheel.widthAnchor.constraint(equalTo: view.widthAnchor, multiplier: 0.70),
            clickWheel.heightAnchor.constraint(equalTo: clickWheel.widthAnchor)
        ])
    }

    private func makeSmoothLcdAmbientImage(
        canvasSize: CGSize,
        lcdRect: CGRect
    ) -> UIImage? {
        let w = canvasSize.width
        let h = canvasSize.height
        guard w > 1, h > 1 else { return nil }

        UIGraphicsBeginImageContextWithOptions(canvasSize, false, 0)
        guard let ctx = UIGraphicsGetCurrentContext() else { return nil }

        // Soft Gaussian backlight halo around the LCD edges
        let haloPath = UIBezierPath(roundedRect: lcdRect.insetBy(dx: 1.0, dy: 1.0), cornerRadius: 8.0)

        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 12.0, color: UIColor.white.withAlphaComponent(0.75).cgColor)
        UIColor.white.setFill()
        haloPath.fill()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 22.0, color: UIColor.white.withAlphaComponent(0.45).cgColor)
        UIColor.white.setFill()
        haloPath.fill()
        ctx.restoreGState()

        let img = UIGraphicsGetImageFromCurrentImageContext()?.withRenderingMode(.alwaysTemplate)
        UIGraphicsEndImageContext()
        return img
    }

    private func makeMirrorFadeMaskImage(size: CGSize) -> UIImage? {
        let w = size.width
        let h = size.height
        guard w > 1, h > 1 else { return nil }

        UIGraphicsBeginImageContextWithOptions(size, false, 0)
        defer { UIGraphicsEndImageContext() }
        guard let ctx = UIGraphicsGetCurrentContext() else { return nil }

        let outerHaloLeft: CGFloat = 0.0
        let lcdSideLeft = min(0.08, 7.0 / w)
        let flatEdgeLeft = min(0.15, 14.0 / w) // exact LCD leading edge
        let flatEdgeRight = max(0.85, (w - 14.0) / w) // exact LCD trailing edge
        let lcdSideRight = max(0.92, (w - 7.0) / w)
        let outerHaloRight: CGFloat = 1.0

        let hColors = [
            UIColor.white.withAlphaComponent(0.0).cgColor,
            UIColor.white.withAlphaComponent(0.48).cgColor,
            UIColor.white.withAlphaComponent(1.0).cgColor,
            UIColor.white.withAlphaComponent(1.0).cgColor,
            UIColor.white.withAlphaComponent(0.48).cgColor,
            UIColor.white.withAlphaComponent(0.0).cgColor
        ] as CFArray
        let hLocations: [CGFloat] = [outerHaloLeft, lcdSideLeft, flatEdgeLeft, flatEdgeRight, lcdSideRight, outerHaloRight]

        if let hGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: hColors, locations: hLocations) {
            ctx.drawLinearGradient(
                hGrad,
                start: CGPoint(x: 0, y: h * 0.5),
                end: CGPoint(x: w, y: h * 0.5),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }

        ctx.setBlendMode(.destinationIn)
        let topLcdEdge = min(0.12, 10.0 / h)
        let topPeak = min(0.28, 28.0 / h)
        let vColors = [
            UIColor.white.withAlphaComponent(0.0).cgColor,
            UIColor.white.withAlphaComponent(0.28).cgColor,
            UIColor.white.withAlphaComponent(0.88).cgColor,
            UIColor.white.withAlphaComponent(0.40).cgColor,
            UIColor.white.withAlphaComponent(0.10).cgColor,
            UIColor.white.withAlphaComponent(0.0).cgColor
        ] as CFArray
        let vLocations: [CGFloat] = [0.0, topLcdEdge, topPeak, 0.56, 0.85, 1.0]

        if let vGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: vColors, locations: vLocations) {
            ctx.drawLinearGradient(
                vGrad,
                start: CGPoint(x: w * 0.5, y: 0),
                end: CGPoint(x: w * 0.5, y: h),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }

        return UIGraphicsGetImageFromCurrentImageContext()
    }

    private func applyThemeToBodyAndWheel() {
        let theme = screenView.theme
        clickWheel.applyTheme(theme)

        switch theme {
        case .darkPod:
            bodyGradient.colors = [
                UIColor(red: 0.035, green: 0.035, blue: 0.043, alpha: 1.0).cgColor,
                UIColor(red: 0.018, green: 0.018, blue: 0.024, alpha: 1.0).cgColor
            ]
        case .sepiaPod:
            bodyGradient.colors = [
                UIColor(red: 0.90, green: 0.85, blue: 0.76, alpha: 1.0).cgColor,
                UIColor(red: 0.80, green: 0.74, blue: 0.63, alpha: 1.0).cgColor
            ]
        case .classicBlue:
            bodyGradient.colors = [
                UIColor(red: 0.965, green: 0.969, blue: 0.976, alpha: 1.0).cgColor,
                UIColor(red: 0.941, green: 0.949, blue: 0.957, alpha: 1.0).cgColor
            ]
        }

        applyGlowColors(currentGlowColor)
    }

    private func applyGlowColors(_ color: UIColor) {
        guard isAmbientGlowEnabled else {
            ambientGlowImageView.alpha = 0.0
            mirrorContainerView.alpha = 0.0
            return
        }
        let isDark = (screenView.theme == .darkPod)
        ambientGlowImageView.tintColor = color
        if !hasFinishedLaunchBoot {
            ambientGlowImageView.alpha = isDark ? 0.14 : 0.08
            mirrorContainerView.alpha = 0.18
            return
        }
        ambientGlowImageView.alpha = isDark ? 0.85 : 0.52
        mirrorContainerView.alpha = isDark ? 1.0 : 0.65
    }

    private func updateAmbientGlow(from image: UIImage?) {
        let reflectionImage = image ?? playingTrackArtwork
        if mirrorReflectionImageView.image !== reflectionImage {
            UIView.transition(
                with: mirrorReflectionImageView,
                duration: 0.35,
                options: [.transitionCrossDissolve]
            ) {
                self.mirrorReflectionImageView.image = reflectionImage
            }
        }

        let glowColor = extractDominantColor(from: reflectionImage) ?? (screenView.theme == .darkPod
            ? UIColor(red: 0.25, green: 0.52, blue: 0.92, alpha: 1.0)
            : UIColor(red: 0.62, green: 0.42, blue: 0.22, alpha: 1.0))

        currentGlowColor = glowColor
        UIView.animate(withDuration: 0.40) {
            self.applyGlowColors(glowColor)
        }
    }

    private func extractDominantColor(from image: UIImage?) -> UIColor? {
        guard let cgImage = image?.cgImage else { return nil }
        let width = 12
        let height = 12
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var rawData = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &rawData,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        var rTotal: CGFloat = 0
        var gTotal: CGFloat = 0
        var bTotal: CGFloat = 0
        let count = CGFloat(width * height)

        for i in stride(from: 0, to: rawData.count, by: 4) {
            rTotal += CGFloat(rawData[i]) / 255.0
            gTotal += CGFloat(rawData[i + 1]) / 255.0
            bTotal += CGFloat(rawData[i + 2]) / 255.0
        }

        let avgColor = UIColor(red: rTotal / count, green: gTotal / count, blue: bTotal / count, alpha: 1.0)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        if avgColor.getHue(&h, saturation: &s, brightness: &b, alpha: &a) {
            return UIColor(hue: h, saturation: min(0.78, max(s * 1.15, 0.24)), brightness: min(0.92, max(b * 1.18, 0.66)), alpha: 1.0)
        }
        return avgColor
    }

    private func setupAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
            UIApplication.shared.beginReceivingRemoteControlEvents()
        } catch {
            print("Audio session error: \(error)")
        }
    }

    private var isLightAppIconActive: Bool {
        return UIApplication.shared.alternateIconName == "AppIconLight"
    }

    private func toggleHomeScreenAppIcon() {
        guard UIApplication.shared.supportsAlternateIcons else { return }
        let nextIconName: String? = isLightAppIconActive ? nil : "AppIconLight"
        UIApplication.shared.setAlternateIconName(nextIconName) { [weak self] _ in
            DispatchQueue.main.async {
                self?.renderTopMenu(restoreIndex: 3)
            }
        }
    }

    private func loadStreamingCatalog(showLoading: Bool = true, transitionDirection: Int = 0) {
        activeStreamingSearchQuery = nil
        if showLoading {
            screenView.showCoverFlowLoading(title: "Streaming", transitionDirection: transitionDirection)
        }
        IPodStreamingLibrary.shared.refreshTracks { [weak self] _ in
            guard let self = self else { return }
            guard let top = self.menuStack.last, case .streamingSongs = top.node, !self.isNowPlayingActive else {
                return
            }
            let pageData = IPodStreamingLibrary.shared.tracksPage(pageIndex: 0)
            let initialIndex = pageData.tracks.isEmpty ? 0 : 1
            self.menuStack[self.menuStack.count - 1] = (.streamingSongs(pageIndex: 0), initialIndex)
            self.renderTopMenu(restoreIndex: initialIndex)
            self.view.setNeedsLayout()
            self.view.layoutIfNeeded()
        }
    }

    private func refreshStreamingList() {
        loadStreamingCatalog(showLoading: true)
    }

    private func presentStreamingSearchPopup() {
        screenView.presentLCDTextInputModal(
            title: "Cari Lagu",
            message: "Judul lagu, artis, atau album",
            placeholder: "Contoh: Tulus, Lover",
            confirmTitle: "Cari",
            cancelTitle: "Batal",
            returnKeyType: .search,
            onConfirm: { [weak self] raw in
                let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !query.isEmpty else { return }
                self?.performStreamingSearch(query: query)
            }
        )
    }

    private func performStreamingSearch(query: String) {
        activeStreamingSearchQuery = query
        screenView.showCoverFlowLoading(title: query)
        IPodStreamingLibrary.shared.searchSongs(query: query) { [weak self] found in
            guard let self = self else { return }
            guard let top = self.menuStack.last, case .streamingSongs = top.node, !self.isNowPlayingActive else {
                return
            }
            let pageData = IPodStreamingLibrary.shared.tracksPage(pageIndex: 0)
            let initialIndex = pageData.tracks.isEmpty ? 0 : 1
            self.menuStack[self.menuStack.count - 1] = (.streamingSongs(pageIndex: 0), initialIndex)
            self.renderTopMenu(restoreIndex: initialIndex)
            self.view.setNeedsLayout()
            self.view.layoutIfNeeded()
            if !found && !IPodStreamingLibrary.shared.lastFetchWasNetworkError {
                self.screenView.showStatusBanner("Lagu tidak ditemukan untuk \"\(query)\"")
            }
        }
    }

    private func triggerShuffleLocalSongs(tracks: [IPodTrack]) {
        guard !tracks.isEmpty else { return }
        var shuffled = tracks.shuffled()
        if currentQueue.indices.contains(currentTrackIndex), shuffled.count > 1 {
            let activeId = currentQueue[currentTrackIndex].id
            if let first = shuffled.first, first.id == activeId {
                shuffled.swapAt(0, Int.random(in: 1..<shuffled.count))
            }
        }
        isShuffleActive = false
        startQueue(tracks: shuffled, at: 0, useRelatedOrder: false)
    }

    private func triggerShuffleStreamingSongs() {
        let pool = IPodStreamingLibrary.shared.allStreamingTracks
        guard !pool.isEmpty else { return }

        var candidates = pool
        if currentQueue.indices.contains(currentTrackIndex), candidates.count > 1 {
            let activeId = currentQueue[currentTrackIndex].id
            candidates.removeAll { $0.id == activeId }
        }
        guard let chosen = candidates.randomElement() ?? pool.randomElement() else { return }

        let wasCoverFlow = screenView.isCoverFlowActive
        isShuffleActive = true
        currentQueue = [chosen]
        currentTrackIndex = 0
        watchdogRecoveriesForCurrentTrack = 0

        playTrack(at: 0, transitionDirection: 0)
        openNowPlayingScreen(animateFromCoverFlow: wasCoverFlow)

        appendRecommendations(for: chosen, replaceUpcoming: true)
    }

    private func appendRecommendations(for seedTrack: IPodTrack, replaceUpcoming: Bool, playNextOnArrival: Bool = false) {
        if !replaceUpcoming {
            if isFetchingMoreRecommendations {
                if playNextOnArrival {
                    pendingPlayNextAfterRecommendations = true
                }
                return
            }
            isFetchingMoreRecommendations = true
            pendingPlayNextAfterRecommendations = playNextOnArrival
        }

        let seedId = seedTrack.id
        let existingVideoIds = Set(currentQueue.compactMap { IPodStreamingLibrary.shared.videoId(for: $0) })
        let excludeIds: Set<String> = replaceUpcoming ? [] : existingVideoIds
        let fetchLimit = replaceUpcoming ? max(1, 25 - currentQueue.count) : 25

        IPodStreamingLibrary.shared.fetchRecommendations(for: seedTrack, excludeVideoIds: excludeIds, limit: fetchLimit) { [weak self] recs in
            guard let self = self else { return }
            let shouldAdvanceOnArrival = playNextOnArrival || (!replaceUpcoming && self.pendingPlayNextAfterRecommendations)
            if !replaceUpcoming {
                self.isFetchingMoreRecommendations = false
                self.pendingPlayNextAfterRecommendations = false
            }
            guard self.isShuffleActive else { return }
            guard self.currentQueue.indices.contains(self.currentTrackIndex),
                  self.currentQueue[self.currentTrackIndex].id == seedId else { return }

            var chosenRecs = recs
            if chosenRecs.isEmpty {
                let fallbackRelated = IPodStreamingLibrary.shared.buildRelatedQueue(
                    startingWith: seedTrack,
                    in: IPodStreamingLibrary.shared.allStreamingTracks
                ).dropFirst().filter {
                    guard !replaceUpcoming, let vid = IPodStreamingLibrary.shared.videoId(for: $0) else { return true }
                    return !excludeIds.contains(vid)
                }.prefix(fetchLimit)
                chosenRecs = Array(fallbackRelated)
            }
            guard !chosenRecs.isEmpty else { return }

            if replaceUpcoming {
                let current = self.currentQueue[self.currentTrackIndex]
                self.currentQueue = [current] + chosenRecs
                self.currentTrackIndex = 0
            } else {
                let existingIds = Set(self.currentQueue.map { $0.id })
                let fresh = chosenRecs.filter { !existingIds.contains($0.id) }
                self.currentQueue.append(contentsOf: fresh)
            }

            if self.isNowPlayingActive {
                self.screenView.updateNowPlayingTrackIndex(self.currentTrackIndex, total: self.currentQueue.count)
            }
            if shouldAdvanceOnArrival && self.currentQueue.indices.contains(self.currentTrackIndex + 1) {
                self.currentTrackIndex += 1
                self.playTrack(at: self.currentTrackIndex, transitionDirection: 1)
            }
        }
    }

    // MARK: - Menu Navigation Engine
    private func rows(for node: IPodMenuNode) -> (title: String, items: [IPodMenuRow]) {
        switch node {
        case .root:
            return ("iPod", [
                IPodMenuRow(title: "Music", hasSubmenu: true),
                IPodMenuRow(title: "Streaming", hasSubmenu: true),
                IPodMenuRow(title: "Now Playing", hasSubmenu: true),
                IPodMenuRow(title: "Settings", hasSubmenu: true)
            ])

        case .music:
            return ("Music", [
                IPodMenuRow(title: "Playlists", hasSubmenu: true),
                IPodMenuRow(title: "Songs", hasSubmenu: true)
            ])

        case .streamingSongs(let pageIndex):
            let pageData = IPodStreamingLibrary.shared.tracksPage(pageIndex: pageIndex)
            return ("Streaming", pageData.tracks.map { IPodMenuRow(title: $0.title, hasSubmenu: false) })

        case .playlists:
            var items = [IPodMenuRow(title: "+ New Playlist...", hasSubmenu: false)]
            let pls = IPodMusicLibrary.shared.playlists
            items.append(contentsOf: pls.map { IPodMenuRow(title: $0.name, hasSubmenu: true, valueBadge: "\($0.tracks.count)") })
            return ("Playlists", items)

        case .playlistTracks(let group):
            if group.tracks.isEmpty {
                return (group.name, [IPodMenuRow(title: "Playlist kosong", hasSubmenu: false)])
            }
            return (group.name, group.tracks.map { IPodMenuRow(title: $0.title, hasSubmenu: false) })

        case .allSongs:
            let songs = IPodMusicLibrary.shared.allTracks
            if songs.isEmpty {
                return ("Songs", [IPodMenuRow(title: "Sinkronkan lagu ke Music/Documents", hasSubmenu: false)])
            }
            return ("Songs", songs.map { IPodMenuRow(title: $0.title, hasSubmenu: false) })

        case .settings:
            return ("Settings", [
                IPodMenuRow(
                    title: "Appearance",
                    hasSubmenu: false,
                    valueBadge: screenView.theme.displayName
                ),
                IPodMenuRow(
                    title: "Ambient Glow",
                    hasSubmenu: false,
                    valueBadge: isAmbientGlowEnabled ? "ON" : "OFF",
                    isPositiveToggle: isAmbientGlowEnabled
                ),
                IPodMenuRow(
                    title: "Playlists Menu",
                    hasSubmenu: false,
                    valueBadge: isPlaylistsMenuEnabled ? "ON" : "OFF",
                    isPositiveToggle: isPlaylistsMenuEnabled
                ),
                IPodMenuRow(
                    title: "App Icon",
                    hasSubmenu: false,
                    valueBadge: isLightAppIconActive ? "Light" : "Dark"
                )
            ])
        }
    }

    private func updateIdleTimerForLyrics() {
        let keepAwake = isNowPlayingActive && (nowPlayingBarMode == .lyrics)
        if UIApplication.shared.isIdleTimerDisabled != keepAwake {
            UIApplication.shared.isIdleTimerDisabled = keepAwake
        }
    }

    private func renderTopMenu(restoreIndex: Int, animateFromNowPlaying: Bool = false, transitionDirection: Int = 0) {
        guard let top = menuStack.last else { return }
        isNowPlayingActive = false
        updateIdleTimerForLyrics()

        if case .allSongs = top.node {
            let songs = IPodMusicLibrary.shared.allTracks
            screenView.showSongsCoverFlow(
                title: "Songs",
                tracks: songs,
                selectedIndex: restoreIndex,
                animateFromNowPlaying: animateFromNowPlaying,
                showStreamingRefresh: false,
                transitionDirection: transitionDirection
            )
            return
        }

        if case .streamingSongs(let pageIndex) = top.node {
            let baseTitle = activeStreamingSearchQuery ?? "Streaming"
            if IPodStreamingLibrary.shared.isFetchingSongs {
                screenView.showCoverFlowLoading(title: baseTitle, transitionDirection: transitionDirection)
                return
            }
            let pageData = IPodStreamingLibrary.shared.tracksPage(pageIndex: pageIndex)
            if pageData.tracks.isEmpty && IPodStreamingLibrary.shared.lastFetchWasNetworkError {
                screenView.showCoverFlowNoInternet(title: baseTitle, transitionDirection: transitionDirection)
                return
            }
            screenView.showSongsCoverFlow(
                title: baseTitle,
                tracks: pageData.tracks,
                selectedIndex: restoreIndex,
                animateFromNowPlaying: animateFromNowPlaying,
                showStreamingRefresh: true,
                searchQuery: activeStreamingSearchQuery,
                transitionDirection: transitionDirection
            )
            return
        }

        updateAmbientGlow(from: playingTrackArtwork)

        let isSettings = {
            if case .settings = top.node { return true }
            return false
        }()

        let content = rows(for: top.node)
        screenView.showMenu(
            title: content.title,
            items: content.items,
            selectedIndex: restoreIndex,
            isModernSettings: isSettings,
            showStreamingRefresh: false,
            transitionDirection: animateFromNowPlaying ? -1 : transitionDirection
        )
    }

    private func pushMenu(_ node: IPodMenuNode) {
        if !menuStack.isEmpty {
            menuStack[menuStack.count - 1].selectedIndex = screenView.selectedIndex
        }
        menuStack.append((node, 0))
        if case .streamingSongs = node {
            loadStreamingCatalog(showLoading: true, transitionDirection: 1)
            return
        }
        renderTopMenu(restoreIndex: 0, transitionDirection: 1)
    }

    // MARK: - Buat Playlist Sinkron ke Aplikasi Music Bawaan
    private func presentCreatePlaylistDialog() {
        screenView.presentLCDTextInputModal(
            title: "New Playlist",
            message: "Nama playlist baru:",
            placeholder: "Contoh: Favorit",
            confirmTitle: "Lanjut Pilih Lagu",
            cancelTitle: "Batal",
            returnKeyType: .next,
            secondaryTitle: "Simpan Kosong",
            onConfirm: { [weak self] raw in
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                let name = trimmed.isEmpty ? "iPod Playlist" : trimmed
                self?.presentTrackSelectionForNewPlaylist(playlistName: name)
            },
            onSecondary: { [weak self] raw in
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                let name = trimmed.isEmpty ? "iPod Playlist" : trimmed
                IPodMusicLibrary.shared.createNativePlaylist(name: name, tracksToAdd: []) { _ in
                    self?.renderTopMenu(restoreIndex: 1)
                }
            }
        )
    }

    private func presentTrackSelectionForNewPlaylist(playlistName: String) {
        let allSongs = IPodMusicLibrary.shared.allTracks
        guard !allSongs.isEmpty else {
            IPodMusicLibrary.shared.createNativePlaylist(name: playlistName, tracksToAdd: []) { [weak self] _ in
                self?.renderTopMenu(restoreIndex: 1)
            }
            return
        }

        let candidateTracks = Array(allSongs.prefix(15))
        let itemTitles = candidateTracks.map { "\($0.title) - \($0.artist)" }
        screenView.presentLCDListPickerModal(
            title: "Isi \"\(playlistName)\"",
            message: "Pilih lagu untuk ditambahkan:",
            items: itemTitles,
            secondaryTitle: "Buat Tanpa Lagu",
            cancelTitle: "Batal",
            onSelectItem: { [weak self] selectedIdx in
                guard candidateTracks.indices.contains(selectedIdx) else { return }
                let chosen = candidateTracks[selectedIdx]
                IPodMusicLibrary.shared.createNativePlaylist(name: playlistName, tracksToAdd: [chosen]) { _ in
                    self?.renderTopMenu(restoreIndex: 1)
                }
            },
            onSecondary: { [weak self] in
                IPodMusicLibrary.shared.createNativePlaylist(name: playlistName, tracksToAdd: []) { _ in
                    self?.renderTopMenu(restoreIndex: 1)
                }
            }
        )
    }

    // MARK: - ClickWheelDelegate
    func clickWheelDidScroll(steps: Int) {
        screenView.dismissBootOverlayImmediatelyIfNeeded()
        if screenView.isModalPresented {
            screenView.moveModalSelection(by: steps)
            return
        }
        if isWheelTimerMode {
            adjustSleepTimer(byMinutes: steps)
            return
        }
        if isNowPlayingActive {
            switch nowPlayingBarMode {
            case .duration:
                seekBy(seconds: Double(steps))
            case .lyrics:
                screenView.scrollLyrics(by: steps)
            }
            return
        }

        screenView.moveSelection(by: steps)
    }

    func clickWheelDidEndScrolling() {
        commitPendingWheelSeek()
    }

    func clickWheelDidPressMenu() {
        pendingWheelSeekTarget = nil
        if screenView.isModalPresented {
            screenView.dismissLCDModal(animated: true)
            return
        }
        if isWheelTimerMode {
            if sleepSetMinutes > 0 || isSleepTimerActive {
                setSleepTimerMinutes(0)
            } else {
                exitWheelTimerMode()
            }
            return
        }
        if isNowPlayingActive {
            if nowPlayingBarMode == .lyrics && screenView.returnToActiveLyricsIfNeeded() {
                return
            }
            let activeIndex: Int
            if let top = menuStack.last, case .allSongs = top.node,
               currentQueue.indices.contains(currentTrackIndex),
               let matchedSongIdx = IPodMusicLibrary.shared.allTracks.firstIndex(where: { $0.id == currentQueue[currentTrackIndex].id }) {
                activeIndex = matchedSongIdx
                menuStack[menuStack.count - 1].selectedIndex = matchedSongIdx
            } else if let top = menuStack.last, case .playlistTracks(let group) = top.node,
                      currentQueue.indices.contains(currentTrackIndex),
                      let matchedSongIdx = group.tracks.firstIndex(where: { $0.id == currentQueue[currentTrackIndex].id }) {
                activeIndex = matchedSongIdx
                menuStack[menuStack.count - 1].selectedIndex = matchedSongIdx
            } else if let top = menuStack.last, case .streamingSongs(let pageIndex) = top.node,
                      currentQueue.indices.contains(currentTrackIndex) {
                let currentTrack = currentQueue[currentTrackIndex]
                let prevSelectedItem = menuStack.last?.selectedIndex ?? 1
                let preferredCatalogIdx = max(0, prevSelectedItem - 1) + 1 + (pageIndex * IPodStreamingLibrary.pageSize)
                let matchedCatalogIdx = IPodStreamingLibrary.shared.ensureTrackInCatalog(
                    currentTrack,
                    preferredIndex: preferredCatalogIdx
                )
                let targetPage = matchedCatalogIdx / IPodStreamingLibrary.pageSize
                let offsetInPage = (matchedCatalogIdx % IPodStreamingLibrary.pageSize) + 1
                activeIndex = offsetInPage
                menuStack[menuStack.count - 1] = (.streamingSongs(pageIndex: targetPage), offsetInPage)
            } else {
                activeIndex = menuStack.last?.selectedIndex ?? 0
            }
            renderTopMenu(restoreIndex: activeIndex, animateFromNowPlaying: true)
            return
        }
        if menuStack.count > 1 {
            menuStack.removeLast()
            let prevIndex = menuStack.last?.selectedIndex ?? 0
            renderTopMenu(restoreIndex: prevIndex, transitionDirection: -1)
        }
    }

    func clickWheelDidLongPressSelect() {
        screenView.dismissBootOverlayImmediatelyIfNeeded()
        guard !screenView.isModalPresented, !isWheelTimerMode else { return }
        pendingWheelSeekTarget = nil
        enterWheelTimerMode()
    }

    func clickWheelDidPressSelect() {
        screenView.dismissBootOverlayImmediatelyIfNeeded()
        pendingWheelSeekTarget = nil
        if screenView.isModalPresented {
            screenView.triggerFocusedModalAction()
            return
        }
        if isWheelTimerMode {
            if sleepSetMinutes > 0 && !isSleepTimerActive {
                activateSleepTimer()
            }
            exitWheelTimerMode()
            return
        }
        if isNowPlayingActive {
            nowPlayingBarMode = (nowPlayingBarMode == .duration) ? .lyrics : .duration
            if nowPlayingBarMode == .lyrics, currentQueue.indices.contains(currentTrackIndex) {
                prefetchLyricsIfNeeded(for: currentQueue[currentTrackIndex])
            }
            updateIdleTimerForLyrics()
            screenView.setNowPlayingBarMode(nowPlayingBarMode)
            return
        }
        guard let top = menuStack.last else { return }
        let idx = screenView.selectedIndex

        switch top.node {
        case .root:
            if idx == 0 {
                if isPlaylistsMenuEnabled {
                    pushMenu(.music)
                } else {
                    pushMenu(.allSongs)
                }
            } else if idx == 1 {
                pushMenu(.streamingSongs(pageIndex: 0))
            } else if idx == 2 {
                if !currentQueue.isEmpty && currentQueue.indices.contains(currentTrackIndex) {
                    if !menuStack.isEmpty {
                        menuStack[menuStack.count - 1].selectedIndex = idx
                    }
                    openNowPlayingScreen(animateFromCoverFlow: false, animateFromMenu: true)
                } else {
                    screenView.showStatusBanner("Belum ada lagu yang diputar")
                }
            } else if idx == 3 {
                pushMenu(.settings)
            }

        case .music:
            switch idx {
            case 0: pushMenu(.playlists)
            case 1: pushMenu(.allSongs)
            default: break
            }

        case .streamingSongs(let pageIndex):
            if screenView.isCoverFlowOffline {
                if let query = activeStreamingSearchQuery, !query.isEmpty {
                    performStreamingSearch(query: query)
                } else {
                    refreshStreamingList()
                }
                return
            }
            if screenView.isSearchItemSelected {
                presentStreamingSearchPopup()
                return
            }
            if screenView.isRefreshItemSelected {
                refreshStreamingList()
                return
            }
            let pageData = IPodStreamingLibrary.shared.tracksPage(pageIndex: pageIndex)
            if let trackIdx = screenView.selectedCoverTrackIndex, pageData.tracks.indices.contains(trackIdx) {
                let chosen = pageData.tracks[trackIdx]
                startQueue(
                    tracks: IPodStreamingLibrary.shared.allStreamingTracks,
                    at: 0,
                    selectedTrack: chosen,
                    useRelatedOrder: true
                )
            }

        case .playlists:
            if idx == 0 {
                presentCreatePlaylistDialog()
            } else {
                let pls = IPodMusicLibrary.shared.playlists
                let plIndex = idx - 1
                if pls.indices.contains(plIndex) {
                    pushMenu(.playlistTracks(pls[plIndex]))
                }
            }

        case .playlistTracks(let group):
            if group.tracks.indices.contains(idx) {
                startQueue(tracks: group.tracks, at: idx, useRelatedOrder: false)
            }

        case .allSongs:
            let songs = IPodMusicLibrary.shared.allTracks
            if songs.indices.contains(idx) {
                startQueue(tracks: songs, at: idx, useRelatedOrder: false)
            }

        case .settings:
            if idx == 0 {
                let allThemes = IPodColorTheme.allCases
                if let currentIdx = allThemes.firstIndex(of: screenView.theme) {
                    let nextTheme = allThemes[(currentIdx + 1) % allThemes.count]
                    screenView.theme = nextTheme
                    UserDefaults.standard.set(nextTheme.storageKey, forKey: "ipod_color_theme")
                    applyThemeToBodyAndWheel()
                }
                renderTopMenu(restoreIndex: 0)
            } else if idx == 1 {
                isAmbientGlowEnabled.toggle()
                UserDefaults.standard.set(isAmbientGlowEnabled, forKey: "ipod_ambient_glow_enabled")
                UIView.animate(withDuration: 0.30) {
                    self.applyGlowColors(self.currentGlowColor)
                }
                renderTopMenu(restoreIndex: 1)
            } else if idx == 2 {
                isPlaylistsMenuEnabled.toggle()
                UserDefaults.standard.set(isPlaylistsMenuEnabled, forKey: "ipod_playlists_enabled")
                renderTopMenu(restoreIndex: 2)
            } else if idx == 3 {
                toggleHomeScreenAppIcon()
            }
        }
    }

    func clickWheelDidPressPlayPause() {
        if isPlaying {
            togglePlayPause()
            return
        }
        if isNowPlayingActive {
            togglePlayPause()
            return
        }

        if let top = menuStack.last {
            switch top.node {
            case .allSongs:
                triggerShuffleLocalSongs(tracks: IPodMusicLibrary.shared.allTracks)
                return
            case .playlistTracks(let group):
                triggerShuffleLocalSongs(tracks: group.tracks)
                return
            case .streamingSongs:
                triggerShuffleStreamingSongs()
                return
            default:
                break
            }
        }

        if player != nil {
            togglePlayPause()
        }
    }

    func clickWheelDidPressNext() {
        playNextTrack()
    }

    func clickWheelDidPressPrevious() {
        playPreviousTrack()
    }

    // MARK: - Native AVPlayer Audio Engine + Stream Watchdog Tweak
    private func startQueue(tracks: [IPodTrack], at index: Int, selectedTrack: IPodTrack? = nil, useRelatedOrder: Bool = false) {
        guard !tracks.isEmpty else { return }
        let targetTrack: IPodTrack
        if let explicit = selectedTrack {
            targetTrack = explicit
        } else if tracks.indices.contains(index) {
            targetTrack = tracks[index]
        } else {
            return
        }

        let wasCoverFlow = screenView.isCoverFlowActive
        if !menuStack.isEmpty {
            if case .streamingSongs = menuStack[menuStack.count - 1].node {
                menuStack[menuStack.count - 1].selectedIndex = screenView.selectedIndex
            } else {
                menuStack[menuStack.count - 1].selectedIndex = index
            }
        }

        if currentQueue.indices.contains(currentTrackIndex),
           (currentQueue[currentTrackIndex].id == targetTrack.id
            || (targetTrack.id.hasPrefix("innertube_")
                && currentQueue[currentTrackIndex].assetURL != nil
                && currentQueue[currentTrackIndex].assetURL == targetTrack.assetURL)),
           player != nil {
            if !isPlaying {
                player?.play()
                isPlaying = true
                screenView.updatePlayState(isPlaying: true)
            }
            openNowPlayingScreen(animateFromCoverFlow: wasCoverFlow)
            return
        }

        if useRelatedOrder {
            isShuffleActive = true
            currentQueue = [targetTrack]
            currentTrackIndex = 0
        } else {
            currentQueue = tracks
            currentTrackIndex = tracks.firstIndex(where: { $0.id == targetTrack.id }) ?? max(0, min(index, tracks.count - 1))
        }

        watchdogRecoveriesForCurrentTrack = 0
        playTrack(at: currentTrackIndex, transitionDirection: 0)
        openNowPlayingScreen(animateFromCoverFlow: wasCoverFlow)
        if useRelatedOrder {
            appendRecommendations(for: targetTrack, replaceUpcoming: true)
        }
    }

    private func openNowPlayingScreen(transitionDirection: Int = 0, animateFromCoverFlow: Bool = false, animateFromMenu: Bool = false) {
        guard currentQueue.indices.contains(currentTrackIndex) else { return }
        let wasAlreadyNowPlaying = isNowPlayingActive
        isNowPlayingActive = true
        if !wasAlreadyNowPlaying {
            nowPlayingBarMode = .duration
            screenView.setNowPlayingBarMode(.duration)
        }
        updateIdleTimerForLyrics()
        let track = currentQueue[currentTrackIndex]
        screenView.showNowPlaying(
            track: track,
            index: currentTrackIndex,
            total: currentQueue.count,
            transitionDirection: transitionDirection,
            animateFromCoverFlow: animateFromCoverFlow,
            animateFromMenu: animateFromMenu
        )
        syncDownloadButtonState(for: track)
    }

    private func syncDownloadButtonState(for track: IPodTrack) {
        let isStreaming = track.id.hasPrefix("innertube_")
        let state = isStreaming ? IPodStreamingLibrary.shared.downloadState(for: track) : nil
        screenView.updateNowPlayingDownloadState(state, isStreamingTrack: isStreaming)
    }

    private func handleNowPlayingDownloadAction() {
        guard currentQueue.indices.contains(currentTrackIndex) else { return }
        let track = currentQueue[currentTrackIndex]
        guard track.id.hasPrefix("innertube_") else { return }

        switch IPodStreamingLibrary.shared.downloadState(for: track) {
        case .notDownloaded:
            IPodStreamingLibrary.shared.downloadTrack(track)
        case .downloading:
            if IPodStreamingLibrary.shared.cancelDownload(for: track) {
                screenView.showStatusBanner("Unduhan dibatalkan")
            }
        case .downloaded:
            screenView.presentLCDConfirmModal(
                title: "Hapus Lagu?",
                message: "Hapus \"\(track.title)\" dari daftar lagu Music?",
                confirmTitle: "Hapus",
                isDestructive: true,
                cancelTitle: "Batal"
            ) { [weak self] in
                if IPodStreamingLibrary.shared.deleteDownloadedTrack(for: track) {
                    self?.screenView.showStatusBanner("Lagu dihapus dari Music")
                }
            }
        }
    }

    private func handleArtworkDeleteRequest(for track: IPodTrack) {
        if track.id.hasPrefix("innertube_") {
            if IPodStreamingLibrary.shared.downloadState(for: track) == .downloaded {
                screenView.presentLCDConfirmModal(
                    title: "Hapus Lagu?",
                    message: "Hapus \"\(track.title)\" dari daftar lagu Music?",
                    confirmTitle: "Hapus",
                    isDestructive: true,
                    cancelTitle: "Batal"
                ) { [weak self] in
                    if IPodStreamingLibrary.shared.deleteDownloadedTrack(for: track) {
                        self?.screenView.showStatusBanner("Lagu dihapus dari Music")
                    }
                }
            } else {
                screenView.showStatusBanner("Lagu belum diunduh")
            }
            return
        }

        guard let fileURL = track.assetURL, fileURL.isFileURL else {
            screenView.showStatusBanner("Lagu Apple Music tidak bisa dihapus")
            return
        }

        screenView.presentLCDConfirmModal(
            title: "Hapus Lagu?",
            message: "Hapus \"\(track.title)\" dari daftar lagu Music?",
            confirmTitle: "Hapus",
            isDestructive: true,
            cancelTitle: "Batal"
        ) { [weak self] in
            self?.deleteLocalMusicTrack(expectedTrackId: track.id, fileURL: fileURL)
        }
    }

    private func deleteLocalMusicTrack(expectedTrackId: String, fileURL: URL) {
        let wasPlayingTarget = currentQueue.indices.contains(currentTrackIndex)
            && currentQueue[currentTrackIndex].id == expectedTrackId
        if wasPlayingTarget {
            clearItemObservers()
            player?.pause()
            player = nil
        }

        do {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
            }
        } catch {
            screenView.showStatusBanner("Gagal menghapus file lagu")
            return
        }

        IPodStreamingLibrary.shared.unregisterDownloadedFile(at: fileURL)
        IPodMusicLibrary.shared.reloadAllSources()

        refreshPlaylistNodesInMenuStack()
        removeTracksFromQueue { $0.id == expectedTrackId }

        if !isNowPlayingActive {
            let preservedIdx = max(0, screenView.selectedIndex)
            renderTopMenu(restoreIndex: preservedIdx)
        }

        screenView.showStatusBanner("Lagu dihapus dari Music")
    }

    private func handleMusicLibraryUpdated() {
        refreshPlaylistNodesInMenuStack()

        let availableLocalIds = Set(IPodMusicLibrary.shared.allTracks.map { $0.id })
        removeTracksFromQueue { !$0.id.hasPrefix("innertube_") && !availableLocalIds.contains($0.id) }

        if !isNowPlayingActive, let top = menuStack.last {
            switch top.node {
            case .allSongs, .playlists, .playlistTracks:
                renderTopMenu(restoreIndex: max(0, screenView.selectedIndex))
            default:
                break
            }
        }
    }

    private func refreshPlaylistNodesInMenuStack() {
        for i in menuStack.indices {
            if case .playlistTracks(let group) = menuStack[i].node {
                if let refreshed = IPodMusicLibrary.shared.playlists.first(where: { $0.name == group.name }) {
                    menuStack[i].node = .playlistTracks(refreshed)
                } else {
                    let emptyGroup = IPodPlaylistGroup(name: group.name, tracks: [], nativePlaylist: group.nativePlaylist)
                    menuStack[i].node = .playlistTracks(emptyGroup)
                }
            }
        }
    }

    private func removeTracksFromQueue(where shouldRemove: (IPodTrack) -> Bool) {
        let indicesToRemove = currentQueue.indices.filter { shouldRemove(currentQueue[$0]) }
        guard !indicesToRemove.isEmpty else { return }

        let deletedCurrent = indicesToRemove.contains(currentTrackIndex)
        if deletedCurrent {
            clearItemObservers()
            player?.pause()
            player = nil
        }

        let removedBeforeCurrent = indicesToRemove.filter { $0 < currentTrackIndex }.count
        currentQueue = currentQueue.enumerated()
            .filter { !shouldRemove($0.element) }
            .map { $0.element }

        if currentQueue.isEmpty {
            isPlaying = false
            playingTrackArtwork = nil
            screenView.updatePlayState(isPlaying: false)
            updateAmbientGlow(from: nil)
            if isNowPlayingActive {
                renderTopMenu(restoreIndex: 0, animateFromNowPlaying: true)
            }
            return
        }

        if deletedCurrent {
            currentTrackIndex = min(currentTrackIndex - removedBeforeCurrent, currentQueue.count - 1)
            playTrack(at: currentTrackIndex, transitionDirection: 1)
        } else {
            currentTrackIndex = max(0, currentTrackIndex - removedBeforeCurrent)
            if isNowPlayingActive {
                screenView.updateNowPlayingTrackIndex(currentTrackIndex, total: currentQueue.count)
            }
        }
    }

    private func clearItemObservers() {
        itemStatusObserver?.invalidate()
        itemStatusObserver = nil
        if let obs = endObserver {
            NotificationCenter.default.removeObserver(obs)
            endObserver = nil
        }
        if let obs = stallObserver {
            NotificationCenter.default.removeObserver(obs)
            stallObserver = nil
        }
        if let obs = failedEndObserver {
            NotificationCenter.default.removeObserver(obs)
            failedEndObserver = nil
        }
    }

    private func resetWatchdogState() {
        lastObservedElapsed = -1
        stuckTicks = 0
        startupStuckTicks = 0
    }

    private func playTrack(at index: Int, transitionDirection: Int = 0, resumeFromSeconds: Double = 0, isWatchdogRetry: Bool = false) {
        guard currentQueue.indices.contains(index) else { return }
        var track = currentQueue[index]
        if track.id.hasPrefix("innertube_"), let cachedArt = IPodStreamingLibrary.shared.cachedArtwork(for: track) {
            track = IPodTrack(
                id: track.id,
                title: track.title,
                artist: track.artist,
                album: track.album,
                duration: track.duration,
                assetURL: track.assetURL,
                mediaItem: track.mediaItem,
                artworkImage: cachedArt
            )
            currentQueue[index] = track
        }

        clearItemObservers()
        resetWatchdogState()
        pendingWheelSeekTarget = nil
        committingWheelSeekTarget = nil
        committingWheelSeekDeadline = 0
        if !isWatchdogRetry {
            watchdogRecoveriesForCurrentTrack = 0
            currentStreamFallbacks = []
            didTryAndroidFallbackForCurrentTrack = false
        }

        isPlaying = true
        playingTrackArtwork = track.artworkImage
        screenView.updatePlayState(isPlaying: true)
        updateAmbientGlow(from: track.artworkImage)

        if isNowPlayingActive && !isWatchdogRetry {
            screenView.showNowPlaying(
                track: track,
                index: index,
                total: currentQueue.count,
                transitionDirection: transitionDirection,
                animateFromCoverFlow: false
            )
            syncDownloadButtonState(for: track)
        }

        if !isWatchdogRetry {
            prefetchLyricsIfNeeded(for: track)
            if track.id.hasPrefix("innertube_") {
                IPodStreamingLibrary.shared.ensureArtworkLoaded(for: track)
            }
        }

        if track.id.hasPrefix("innertube_") {
            let preferAlternate = isWatchdogRetry && didTryAndroidFallbackForCurrentTrack
            IPodStreamingLibrary.shared.resolvePlayableAudio(
                for: track,
                forceRefresh: isWatchdogRetry,
                preferAlternateClient: preferAlternate
            ) { [weak self] result in
                guard let self = self else { return }
                guard self.currentQueue.indices.contains(self.currentTrackIndex),
                      self.currentQueue[self.currentTrackIndex].id == track.id else { return }

                switch result {
                case .playable(let stream):
                    var updatedTrack = self.currentQueue[self.currentTrackIndex]
                    if let realDur = stream.duration, realDur > 0 {
                        updatedTrack = IPodTrack(
                            id: updatedTrack.id,
                            title: updatedTrack.title,
                            artist: updatedTrack.artist,
                            album: updatedTrack.album,
                            duration: realDur,
                            assetURL: updatedTrack.assetURL,
                            mediaItem: updatedTrack.mediaItem,
                            artworkImage: updatedTrack.artworkImage
                        )
                        self.currentQueue[self.currentTrackIndex] = updatedTrack
                        if self.isNowPlayingActive {
                            self.screenView.updateProgress(elapsed: resumeFromSeconds, duration: realDur)
                        }
                        if IPodLyricsService.shared.cachedLyrics(for: updatedTrack.id) == nil {
                            self.prefetchLyricsIfNeeded(for: updatedTrack)
                        }
                    }
                    self.currentStreamFallbacks = stream.fallbackCandidates
                    self.startAVPlayer(with: stream.url, userAgent: stream.userAgent, track: updatedTrack, resumeFromSeconds: resumeFromSeconds)
                case .failed(let reason):
                    self.screenView.showStatusBanner("Gagal Putar: \(reason)")
                    self.playNextTrack()
                }
            }
            return
        }

        if let url = track.assetURL {
            startAVPlayer(with: url, userAgent: nil, track: track, resumeFromSeconds: resumeFromSeconds)
        } else {
            isPlaying = false
            screenView.updatePlayState(isPlaying: false)
            screenView.showStatusBanner("Gagal Putar: Asset URL kosong")
        }
    }

    private func startAVPlayer(with url: URL, userAgent: String?, track: IPodTrack, resumeFromSeconds: Double = 0) {
        clearItemObservers()
        let asset: AVURLAsset
        if url.isFileURL || userAgent == nil {
            asset = AVURLAsset(url: url)
        } else {
            let headers: [String: String] = ["User-Agent": userAgent!]
            asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        }
        let item = AVPlayerItem(asset: asset)
        if !url.isFileURL {
            item.preferredForwardBufferDuration = 20.0
        }

        let avPlayer = AVPlayer(playerItem: item)
        avPlayer.automaticallyWaitsToMinimizeStalling = true
        avPlayer.volume = sleepVolumeScale
        player = avPlayer
        if resumeFromSeconds > 1.0 {
            let seekTarget = CMTime(seconds: resumeFromSeconds, preferredTimescale: 600)
            player?.seek(to: seekTarget, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                self?.player?.play()
            }
        } else {
            player?.play()
        }

        itemStatusObserver = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard self.currentQueue.indices.contains(self.currentTrackIndex),
                      self.currentQueue[self.currentTrackIndex].id == track.id else { return }

                switch observedItem.status {
                case .readyToPlay:
                    let dur = CMTimeGetSeconds(observedItem.duration)
                    if dur.isFinite && dur > 0 {
                        self.updateNowPlayingInfo(track: track, elapsed: max(0, CMTimeGetSeconds(observedItem.currentTime())))
                    }
                case .failed:
                    self.handlePlayerItemFailure(for: track, item: observedItem)
                default:
                    break
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            self?.playNextTrack()
        }

        stallObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemPlaybackStalled,
            object: item,
            queue: .main
        ) { [weak self] _ in
            guard let self = self, self.isPlaying else { return }
            // Give AVPlayer a chance to buffer & resume smoothly instead of tearing it down immediately
            if self.player?.rate == 0 && item.isPlaybackLikelyToKeepUp {
                self.player?.play()
            }
        }

        failedEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            self?.handlePlayerItemFailure(for: track, item: item)
        }

        startProgressTimer()
        updateNowPlayingInfo(track: track, elapsed: resumeFromSeconds)
    }

    private func handlePlayerItemFailure(for track: IPodTrack, item: AVPlayerItem) {
        guard currentQueue.indices.contains(currentTrackIndex),
              currentQueue[currentTrackIndex].id == track.id else { return }

        if !currentStreamFallbacks.isEmpty {
            let nextCandidate = currentStreamFallbacks.removeFirst()
            let curSec = CMTimeGetSeconds(item.currentTime())
            let resumeSec = (curSec.isFinite && curSec > 1.0) ? curSec : 0
            resetWatchdogState()
            startAVPlayer(with: nextCandidate.url, userAgent: nextCandidate.userAgent, track: track, resumeFromSeconds: resumeSec)
            return
        }

        if track.id.hasPrefix("innertube_") && !didTryAndroidFallbackForCurrentTrack {
            didTryAndroidFallbackForCurrentTrack = true
            IPodStreamingLibrary.shared.invalidateCachedURL(for: track)
            playTrack(at: currentTrackIndex, transitionDirection: 0, resumeFromSeconds: 0, isWatchdogRetry: true)
            return
        }

        let errDesc = item.error?.localizedDescription ?? "Stream gagal dimuat"
        screenView.showStatusBanner("Gagal Putar: \(errDesc)")
        triggerWatchdogRecovery(for: track, item: item)
    }

    private func triggerWatchdogRecovery(for track: IPodTrack, item: AVPlayerItem) {
        guard isPlaying, currentQueue.indices.contains(currentTrackIndex),
              currentQueue[currentTrackIndex].id == track.id else { return }

        let currentSec = CMTimeGetSeconds(item.currentTime())
        let safeSec = currentSec.isFinite && currentSec > 0 ? currentSec : max(0, lastObservedElapsed)
        let totalDur = CMTimeGetSeconds(item.duration)

        if totalDur.isFinite && totalDur > 5.0 && safeSec >= totalDur - 2.5 {
            playNextTrack()
            return
        }

        if !currentStreamFallbacks.isEmpty {
            let nextCandidate = currentStreamFallbacks.removeFirst()
            resetWatchdogState()
            startAVPlayer(with: nextCandidate.url, userAgent: nextCandidate.userAgent, track: track, resumeFromSeconds: safeSec)
            return
        }

        if watchdogRecoveriesForCurrentTrack < 3 {
            watchdogRecoveriesForCurrentTrack += 1
            didTryAndroidFallbackForCurrentTrack = true
            resetWatchdogState()
            IPodStreamingLibrary.shared.invalidateCachedURL(for: track)
            playTrack(at: currentTrackIndex, transitionDirection: 0, resumeFromSeconds: safeSec, isWatchdogRetry: true)
            return
        }

        playNextTrack()
    }

    private func enterWheelTimerMode() {
        barModeBeforeWheelTimer = nowPlayingBarMode
        isWheelTimerMode = true
        screenView.setSleepTimerHeaderActive(true, animated: true)
        clickWheel.updateSleepTimer(
            setMinutes: sleepSetMinutes,
            elapsedSeconds: sleepElapsedSeconds,
            isActive: isSleepTimerActive,
            isEditing: true
        )
    }

    private func exitWheelTimerMode() {
        isWheelTimerMode = false
        if isNowPlayingActive && nowPlayingBarMode != barModeBeforeWheelTimer {
            nowPlayingBarMode = barModeBeforeWheelTimer
            updateIdleTimerForLyrics()
            screenView.setNowPlayingBarMode(nowPlayingBarMode)
        }
        screenView.setSleepTimerHeaderActive(false, animated: true)
        clickWheel.updateSleepTimer(
            setMinutes: sleepSetMinutes,
            elapsedSeconds: sleepElapsedSeconds,
            isActive: isSleepTimerActive,
            isEditing: false
        )
    }

    private func adjustSleepTimer(byMinutes delta: Int) {
        let nextMinutes = min(max(0, sleepSetMinutes + delta), 60)
        setSleepTimerMinutes(nextMinutes)
    }

    private func setSleepTimerMinutes(_ minutes: Int) {
        sleepCountdownTimer?.invalidate()
        sleepCountdownTimer = nil
        sleepFadeTimer?.invalidate()
        sleepFadeTimer = nil
        sleepVolumeScale = 1.0
        player?.volume = 1.0
        isSleepTimerActive = false

        sleepSetMinutes = min(max(0, minutes), 60)
        sleepElapsedSeconds = 0
        clickWheel.updateSleepTimer(
            setMinutes: sleepSetMinutes,
            elapsedSeconds: 0,
            isActive: false,
            isEditing: isWheelTimerMode
        )
    }

    private func startSleepAudioFadeOut(duration: TimeInterval) {
        sleepFadeTimer?.invalidate()
        let safeDuration = max(duration, 0.5)
        let startTime = Date().timeIntervalSinceReferenceDate
        sleepFadeTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] timer in
            guard let self = self, self.isSleepTimerActive else {
                timer.invalidate()
                return
            }
            let elapsed = Date().timeIntervalSinceReferenceDate - startTime
            let progress = min(max(elapsed / safeDuration, 0.0), 1.0)
            // Smooth ease-out volume ramp down to 0
            let nextVol = Float(pow(1.0 - progress, 1.4))
            self.sleepVolumeScale = nextVol
            self.player?.volume = nextVol
            if progress >= 1.0 {
                timer.invalidate()
            }
        }
    }

    private func activateSleepTimer() {
        guard sleepSetMinutes >= 1 else { return }

        sleepFadeTimer?.invalidate()
        sleepFadeTimer = nil
        sleepVolumeScale = 1.0
        player?.volume = 1.0
        isSleepTimerActive = true
        sleepElapsedSeconds = 0
        clickWheel.updateSleepTimer(
            setMinutes: sleepSetMinutes,
            elapsedSeconds: 0,
            isActive: true,
            isEditing: false
        )

        sleepCountdownTimer?.invalidate()
        sleepCountdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            let targetSeconds = self.sleepSetMinutes * 60
            self.sleepElapsedSeconds = min(targetSeconds, self.sleepElapsedSeconds + 1)
            self.clickWheel.updateSleepTimer(
                setMinutes: self.sleepSetMinutes,
                elapsedSeconds: self.sleepElapsedSeconds,
                isActive: true,
                isEditing: self.isWheelTimerMode
            )
            let remaining = targetSeconds - self.sleepElapsedSeconds
            if remaining <= 5 && remaining > 0 && self.sleepFadeTimer == nil {
                self.startSleepAudioFadeOut(duration: TimeInterval(remaining))
            }
            if self.sleepElapsedSeconds >= targetSeconds {
                self.sleepCountdownTimer?.invalidate()
                self.sleepCountdownTimer = nil
                self.sleepFadeTimer?.invalidate()
                self.sleepFadeTimer = nil
                self.isSleepTimerActive = false
                self.sleepSetMinutes = 0
                self.sleepElapsedSeconds = 0
                self.clickWheel.updateSleepTimer(
                    setMinutes: 0,
                    elapsedSeconds: 0,
                    isActive: false,
                    isEditing: self.isWheelTimerMode
                )
                if self.isPlaying {
                    self.togglePlayPause()
                }
                UIApplication.shared.isIdleTimerDisabled = false
                self.sleepVolumeScale = 1.0
                self.player?.volume = 1.0
                self.screenView.showStatusBanner("Waktu tidur selesai • Musik dijeda")
            }
        }
    }

    private func seekBy(seconds delta: Double) {
        guard let player = player, currentQueue.indices.contains(currentTrackIndex) else { return }
        let track = currentQueue[currentTrackIndex]
        let itemDur = player.currentItem.map { CMTimeGetSeconds($0.duration) } ?? track.duration
        let validDur = (itemDur.isFinite && itemDur > 0) ? itemDur : track.duration
        guard validDur > 0 else { return }

        let rawCurrent = CMTimeGetSeconds(player.currentTime())
        let liveElapsed = rawCurrent.isFinite ? max(0.0, rawCurrent) : max(0.0, lastObservedElapsed)
        let baseSec = pendingWheelSeekTarget ?? liveElapsed
        let maxTarget = max(0.0, validDur - 0.5)
        let targetSec = min(max(0.0, baseSec + delta), maxTarget)

        pendingWheelSeekTarget = targetSec
        screenView.updateProgress(elapsed: liveElapsed, duration: validDur, previewSeekTarget: targetSec)
    }

    private func commitPendingWheelSeek() {
        guard let targetSec = pendingWheelSeekTarget else { return }
        pendingWheelSeekTarget = nil
        guard isNowPlayingActive, nowPlayingBarMode == .duration, !isWheelTimerMode,
              let player = player, currentQueue.indices.contains(currentTrackIndex) else { return }

        let track = currentQueue[currentTrackIndex]
        let itemDur = player.currentItem.map { CMTimeGetSeconds($0.duration) } ?? track.duration
        let validDur = (itemDur.isFinite && itemDur > 0) ? itemDur : track.duration
        guard validDur > 0 else { return }

        let clampedTarget = min(max(0.0, targetSec), max(0.0, validDur - 0.5))
        committingWheelSeekTarget = clampedTarget
        committingWheelSeekDeadline = Date().timeIntervalSinceReferenceDate + 1.2
        resetWatchdogState()
        lastObservedElapsed = clampedTarget
        screenView.updateProgress(elapsed: clampedTarget, duration: validDur)

        let targetTime = CMTime(seconds: clampedTarget, preferredTimescale: 600)
        player.seek(to: targetTime, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async {
                if self?.committingWheelSeekTarget == clampedTarget {
                    self?.committingWheelSeekTarget = nil
                    self?.committingWheelSeekDeadline = 0
                }
                if self?.isPlaying == true && player.rate == 0 {
                    player.play()
                }
            }
        }
        updateNowPlayingInfo(track: track, elapsed: clampedTarget)
    }

    private func togglePlayPause() {
        guard let player = player, currentQueue.indices.contains(currentTrackIndex) else {
            return
        }
        if isPlaying {
            player.pause()
            isPlaying = false
            resetWatchdogState()
        } else {
            player.play()
            isPlaying = true
            resetWatchdogState()
        }
        screenView.updatePlayState(isPlaying: isPlaying)
        let track = currentQueue[currentTrackIndex]
        let elapsed = CMTimeGetSeconds(player.currentTime())
        updateNowPlayingInfo(track: track, elapsed: elapsed.isFinite ? elapsed : 0)
    }

    private func playNextTrack() {
        guard !currentQueue.isEmpty else { return }
        if isShuffleActive,
           currentTrackIndex == currentQueue.count - 1,
           currentQueue[currentTrackIndex].id.hasPrefix("innertube_") {
            let active = currentQueue[currentTrackIndex]
            screenView.showStatusBanner("Mencari lagu berikutnya...")
            appendRecommendations(for: active, replaceUpcoming: currentQueue.count == 1, playNextOnArrival: true)
            return
        }
        currentTrackIndex = (currentTrackIndex + 1) % currentQueue.count
        playTrack(at: currentTrackIndex, transitionDirection: 1)
        if isShuffleActive && currentTrackIndex == currentQueue.count - 1 {
            let active = currentQueue[currentTrackIndex]
            if active.id.hasPrefix("innertube_") {
                appendRecommendations(for: active, replaceUpcoming: false)
            }
        }
    }

    private func playPreviousTrack() {
        guard !currentQueue.isEmpty else { return }
        if let player = player, CMTimeGetSeconds(player.currentTime()) > 4.0 {
            player.seek(to: .zero)
            resetWatchdogState()
            return
        }
        currentTrackIndex = (currentTrackIndex - 1 + currentQueue.count) % currentQueue.count
        playTrack(at: currentTrackIndex, transitionDirection: -1)
    }

    private func prefetchLyricsIfNeeded(for track: IPodTrack) {
        if let cached = IPodLyricsService.shared.cachedLyrics(for: track.id) {
            let curElapsed = player.map { CMTimeGetSeconds($0.currentTime()) } ?? 0
            screenView.applyLyrics(cached, for: track.id, currentElapsed: curElapsed.isFinite ? curElapsed : 0)
            return
        }
        screenView.setLyricsLoading(for: track.id)
        IPodLyricsService.shared.fetchLyrics(for: track) { [weak self] lyrics in
            guard let self = self,
                  self.currentQueue.indices.contains(self.currentTrackIndex),
                  self.currentQueue[self.currentTrackIndex].id == track.id else { return }
            let curElapsed = self.player.map { CMTimeGetSeconds($0.currentTime()) } ?? 0
            self.screenView.applyLyrics(lyrics, for: track.id, currentElapsed: curElapsed.isFinite ? curElapsed : 0)
        }
    }

    private func startProgressTimer() {
        playbackTimer?.invalidate()
        playbackTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self = self, let player = self.player, let item = player.currentItem,
                  self.currentQueue.indices.contains(self.currentTrackIndex) else { return }
            let track = self.currentQueue[self.currentTrackIndex]
            let elapsed = CMTimeGetSeconds(player.currentTime())
            let itemDur = CMTimeGetSeconds(item.duration)
            let validDur = (itemDur.isFinite && itemDur > 0) ? itemDur : track.duration

            if elapsed.isFinite {
                let now = Date().timeIntervalSinceReferenceDate
                if let previewTarget = self.pendingWheelSeekTarget {
                    self.screenView.updateProgress(elapsed: elapsed, duration: validDur, previewSeekTarget: previewTarget)
                    self.updateNowPlayingInfo(track: track, elapsed: elapsed)
                } else if let commitTarget = self.committingWheelSeekTarget, now < self.committingWheelSeekDeadline {
                    if abs(elapsed - commitTarget) < 1.5 {
                        self.committingWheelSeekTarget = nil
                        self.committingWheelSeekDeadline = 0
                        self.screenView.updateProgress(elapsed: elapsed, duration: validDur)
                        self.updateNowPlayingInfo(track: track, elapsed: elapsed)
                    } else {
                        self.screenView.updateProgress(elapsed: commitTarget, duration: validDur)
                    }
                } else {
                    self.committingWheelSeekTarget = nil
                    self.committingWheelSeekDeadline = 0
                    self.screenView.updateProgress(elapsed: elapsed, duration: validDur)
                    self.updateNowPlayingInfo(track: track, elapsed: elapsed)
                }

                if self.isPlaying && player.rate == 0 {
                    if item.status == .readyToPlay && item.isPlaybackLikelyToKeepUp {
                        player.play()
                    }
                    if elapsed <= 5.0 {
                        self.startupStuckTicks += 1
                        if self.startupStuckTicks >= 32 {
                            self.triggerWatchdogRecovery(for: track, item: item)
                        }
                    } else if abs(elapsed - self.lastObservedElapsed) < 0.25 {
                        self.stuckTicks += 1
                        if self.stuckTicks >= 20 {
                            self.triggerWatchdogRecovery(for: track, item: item)
                        }
                    } else {
                        self.lastObservedElapsed = elapsed
                        self.stuckTicks = 0
                    }
                } else {
                    self.lastObservedElapsed = elapsed
                    self.stuckTicks = 0
                    self.startupStuckTicks = 0
                }
            } else if self.isPlaying && player.rate == 0 {
                self.startupStuckTicks += 1
                if self.startupStuckTicks >= 24 {
                    self.triggerWatchdogRecovery(for: track, item: item)
                }
            }
        }
    }

    private func updateNowPlayingInfo(track: IPodTrack, elapsed: TimeInterval) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: track.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if let art = track.artworkImage {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: art.size) { _ in art }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func setupRemoteCommands() {
        let cc = MPRemoteCommandCenter.shared()
        cc.playCommand.isEnabled = true
        cc.playCommand.addTarget { [weak self] _ in
            if self?.isPlaying == false { self?.togglePlayPause() }
            return .success
        }
        cc.pauseCommand.isEnabled = true
        cc.pauseCommand.addTarget { [weak self] _ in
            if self?.isPlaying == true { self?.togglePlayPause() }
            return .success
        }
        cc.togglePlayPauseCommand.isEnabled = true
        cc.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.togglePlayPause()
            return .success
        }
        cc.nextTrackCommand.isEnabled = true
        cc.nextTrackCommand.addTarget { [weak self] _ in
            self?.playNextTrack()
            return .success
        }
        cc.previousTrackCommand.isEnabled = true
        cc.previousTrackCommand.addTarget { [weak self] _ in
            self?.playPreviousTrack()
            return .success
        }
    }
}