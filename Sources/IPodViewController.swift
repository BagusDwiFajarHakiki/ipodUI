import UIKit
import AVFoundation
import MediaPlayer

enum IPodMenuNode {
    case root
    case music
    case playlists
    case playlistTracks(IPodPlaylistGroup)
    case playlistSongPicker(playlistId: String)
    case allSongs
    case streamingSongs(pageIndex: Int)
    case videos(pageIndex: Int)
    case radio(pageIndex: Int)
    case podcasts
    case podcastEpisodes(IPodPodcastShow)
    case settings
}

class IPodViewController: UIViewController, ClickWheelDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    private let bodyGradient = CAGradientLayer()
    private let ambientGlowImageView = UIImageView()
    private let mirrorContainerView = UIView()
    private let mirrorReflectionImageView = UIImageView()
    private let mirrorMaskView = UIImageView()
    private let screenView = IPodScreenView()
    private let clickWheel = ClickWheelView()

    private var menuStack: [(node: IPodMenuNode, selectedIndex: Int)] = [(.root, 0)]
    private enum IPodRootMenuAction {
        case offlineMusic
        case streaming
        case videos
        case radio
        case podcasts
    }

    private var lastSelectedRootAction: IPodRootMenuAction?
    private var pendingCoverEditPlaylistId: String?
    private var isPerformingCoverFlowDeleteAnimation = false
    private var trackChangeSequenceToken: Int = 0
    private var isNowPlayingActive = false
    private var nowPlayingBarMode: IPodNowPlayingBarMode = .duration
    private var activeStreamingSearchQuery: String?
    private var activeVideoSearchQuery: String?
    private var activeRadioSearchQuery: String?
    private var activePodcastSearchQuery: String?
    private var portraitShellConstraints: [NSLayoutConstraint] = []
    private var clickWheelBottomConstraint: NSLayoutConstraint!
    private let videoFullscreenOverlay = IPodVideoPlayerOverlayView()
    private var isLandscapeVideoFullscreen = false
    private var isVideoAudioOnlyMode = false
    private var currentVideoStream: IPodResolvedVideoStream?
    private var activeVideoQuality: IPodVideoQualityOption?
    private var currentPlayerURL: URL?
    private var sleepSetMinutes: Int = 0
    private var sleepElapsedSeconds: Int = 0
    private var isSleepTimerActive: Bool = false
    private var isWheelTimerMode: Bool = false
    private var barModeBeforeWheelTimer: IPodNowPlayingBarMode = .duration
    private var sleepCountdownTimer: Timer?
    private var sleepFadeTimer: Timer?
    private var sleepVolumeScale: Float = 1.0
    private let isPlaylistsMenuEnabled: Bool = true
    private var isAmbientGlowEnabled: Bool = true
    private var currentGlowColor = UIColor(red: 0.25, green: 0.52, blue: 0.92, alpha: 1.0)
    private var playingTrackArtwork: UIImage?
    private let dominantColorCache = NSMapTable<UIImage, UIColor>.weakToStrongObjects()
    private var pendingGlowWorkItem: DispatchWorkItem?
    private var lastGlowSize: CGSize = .zero
    private var lastMirrorSize: CGSize = .zero
    private var hasStartedLaunchBoot = false
    private var hasFinishedLaunchBoot = false
    private var launchedFromLockPod = false
    private var didNotifyLockPodReady = false
    private var didAutoEnterAudioOnlyForScreenLock = false
    private var pendingLockScreenAudioOnlyWorkItem: DispatchWorkItem?
    private var screenLockBackgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var audioTransitionBackgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var isMusicLibraryLoaded = false
    private var pendingShuffleAllSongsOnLibraryLoad = false
    private var wasPlayingBeforeInterruption = false
    private var hasRegisteredAudioSessionObservers = false
    private weak static var activeLockPodObserverTarget: IPodViewController?
    private static var hasRegisteredLockPodUnlockObserver = false

    private var player: AVPlayer?
    private var playbackTimer: Timer?
    private var endObserver: Any?
    private var stallObserver: Any?
    private var failedEndObserver: Any?
    private var itemStatusObserver: NSKeyValueObservation?
    private var itemPresentationSizeObserver: NSKeyValueObservation?
    private var playerTimeControlObserver: NSKeyValueObservation?
    private var currentQueue: [IPodTrack] = []
    private var currentTrackIndex: Int = 0
    private var activeQueuePlaylistId: String?
    private var isPlaying = false
    private var isShuffleActive = false
    private var isFetchingMoreRecommendations = false
    private var pendingPlayNextAfterRecommendations = false
    private var shouldRecordCurrentVideoAsFavorite = true
    private var currentVideoSessionTrack: IPodTrack?
    private var currentVideoSessionIsFavoriteSeed = true
    private var currentVideoAccumulatedWatchSeconds: TimeInterval = 0
    private var currentVideoKnownDuration: TimeInterval = 0
    private var currentVideoLastWatchTickAt: CFTimeInterval = 0
    private var currentVideoDidRewind = false
    private var currentVideoDidBeginPlayback = false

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
    private var radioAccumulatedSeconds: TimeInterval = 0
    private var radioSessionStartRawOffset: TimeInterval? = nil
    private var isLiveStreamBehindEdge = false
    private var liveSeekHoldUntil: TimeInterval = 0
    private var liveEdgeLatency: TimeInterval = 10.0
    private var committingLandscapeSeekTarget: TimeInterval?
    private var committingLandscapeSeekDeadline: TimeInterval = 0
    private var landscapeTransitionToken: Int = 0
    private var audioHandoffToken: Int = 0
    private var audioHandoffBypassUntil: CFTimeInterval = 0
    private var unlockVideoSurfaceToken: Int = 0
    private var isAwaitingDeferredVideoSurfaceRebind = false
    private weak var activeLandscapeTransitionSnap: UIView?
    private var lastNowPlayingSyncTime: CFTimeInterval = 0
    private weak var lastNowPlayingArtworkImage: UIImage?
    private var cachedNowPlayingArtwork: MPMediaItemArtwork?

    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge {
        return [.top]
    }

    override var prefersStatusBarHidden: Bool {
        return true
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        return isLandscapeVideoFullscreen ? .landscape : .portrait
    }

    override var shouldAutorotate: Bool {
        return true
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        launchedFromLockPod = consumeLockPodUnlockLaunchMarker()
        let shouldQuickShuffleFromLockPod = consumeLockPodShuffleLaunchMarker()
        isAmbientGlowEnabled = UserDefaults.standard.object(forKey: "ipod_ambient_glow_enabled") as? Bool ?? true
        _ = IPodAppearancePreferences.shared
        screenView.theme = IPodColorTheme.from(storageKey: UserDefaults.standard.string(forKey: "ipod_color_theme"))
        if launchedFromLockPod || shouldQuickShuffleFromLockPod {
            hasStartedLaunchBoot = true
            hasFinishedLaunchBoot = true
            screenView.skipLaunchBootOverlaySynchronously()
        }
        if shouldQuickShuffleFromLockPod {
            pendingShuffleAllSongsOnLibraryLoad = true
        }
        setupBodyAndLayout()
        applyThemeToBodyAndWheel()
        IPodAppearancePreferences.shared.persistAllToUserDefaults()
        syncAppearanceToLockPod()
        syncLandscapeVideoModeToLockPod(false)
        syncSleepTimerToLockPod(endTimestamp: 0, totalSeconds: 0)
        if launchedFromLockPod {
            DispatchQueue.main.async { [weak self] in
                self?.setupAudioSession()
                self?.setupRemoteCommands()
            }
        } else {
            setupAudioSession()
            setupRemoteCommands()
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppDidEnterBackgroundForVideo),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppWillEnterForegroundForVideo),
            name: UIApplication.willEnterForegroundNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppDidBecomeActiveForLockPod),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
        registerLockPodWillUnlockObserverIfNeeded()

        clickWheel.delegate = self

        screenView.onActiveCoverImageChanged = { [weak self] image in
            self?.updateAmbientGlow(from: image)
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
                self.screenView.showStatusBanner("Saved to Library")
            } else {
                let reason = errorMessage ?? "Try again"
                self.screenView.showStatusBanner("Download failed: \(reason)")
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

        IPodRadioLibrary.shared.onStationArtworkLoaded = { [weak self] trackId, image in
            guard let self = self else { return }
            self.screenView.updateCoverTrackArtwork(trackId: trackId, image: image)
            for qIdx in self.currentQueue.indices where self.currentQueue[qIdx].id == trackId {
                let old = self.currentQueue[qIdx]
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

        IPodVideoLibrary.shared.onVideoArtworkLoaded = { [weak self] trackId, image in
            guard let self = self else { return }
            self.screenView.updateCoverTrackArtwork(trackId: trackId, image: image)
            for qIdx in self.currentQueue.indices where self.currentQueue[qIdx].id == trackId {
                let old = self.currentQueue[qIdx]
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

        IPodPodcastLibrary.shared.onArtworkLoaded = { [weak self] trackId, image in
            guard let self = self else { return }
            self.screenView.updateCoverTrackArtwork(trackId: trackId, image: image)
            for qIdx in self.currentQueue.indices where self.currentQueue[qIdx].id == trackId {
                let old = self.currentQueue[qIdx]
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
            guard let self = self else { return }
            self.isMusicLibraryLoaded = true
            if self.pendingShuffleAllSongsOnLibraryLoad {
                self.pendingShuffleAllSongsOnLibraryLoad = false
                self.handleShuffleSongsRequestFromLockPod()
            }
            guard !self.isNowPlayingActive, let top = self.menuStack.last else { return }
            switch top.node {
            case .allSongs:
                let preservedIdx = self.screenView.selectedIndex
                let restoreIdx = (preservedIdx == 0 && self.isPlaylistsMenuEnabled && !IPodMusicLibrary.shared.allTracks.isEmpty) ? 1 : preservedIdx
                self.renderTopMenu(restoreIndex: restoreIdx)
            case .playlists, .playlistTracks, .playlistSongPicker:
                let preservedIdx = self.screenView.selectedIndex
                self.renderTopMenu(restoreIndex: preservedIdx)
            default:
                break
            }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if launchedFromLockPod && !didNotifyLockPodReady {
            didNotifyLockPodReady = true
            view.layoutIfNeeded()
            DispatchQueue.main.async { [weak self] in
                self?.postAppReadyToLockPod()
            }
        }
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
        if !isLandscapeVideoFullscreen, view.bounds.width > 1 {
            let targetBottom = -(view.bounds.width * 0.15)
            if abs(clickWheelBottomConstraint.constant - targetBottom) > 0.25 {
                clickWheelBottomConstraint.constant = targetBottom
            }
        }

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

        mirrorContainerView.clipsToBounds = true
        mirrorContainerView.isUserInteractionEnabled = false
        mirrorContainerView.translatesAutoresizingMaskIntoConstraints = false
        mirrorContainerView.mask = mirrorMaskView
        view.addSubview(mirrorContainerView)

        mirrorReflectionImageView.contentMode = .scaleAspectFill
        mirrorReflectionImageView.clipsToBounds = true
        mirrorReflectionImageView.alpha = 0.36
        mirrorReflectionImageView.transform = .identity
        mirrorReflectionImageView.translatesAutoresizingMaskIntoConstraints = false
        mirrorContainerView.addSubview(mirrorReflectionImageView)

        ambientGlowImageView.contentMode = .scaleToFill
        ambientGlowImageView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(ambientGlowImageView)

        screenView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(screenView)

        clickWheel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(clickWheel)

        videoFullscreenOverlay.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(videoFullscreenOverlay)
        setupVideoFullscreenCallbacks()

        clickWheelBottomConstraint = clickWheel.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -48)

        portraitShellConstraints = [
            screenView.topAnchor.constraint(equalTo: view.topAnchor, constant: 14),
            screenView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            screenView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            screenView.heightAnchor.constraint(equalTo: screenView.widthAnchor, multiplier: 234.0 / 292.0),

            ambientGlowImageView.topAnchor.constraint(equalTo: view.topAnchor),
            ambientGlowImageView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ambientGlowImageView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            ambientGlowImageView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            mirrorContainerView.topAnchor.constraint(equalTo: screenView.bottomAnchor, constant: -36),
            mirrorContainerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            mirrorContainerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            mirrorContainerView.bottomAnchor.constraint(equalTo: clickWheel.centerYAnchor, constant: 14),

            mirrorReflectionImageView.topAnchor.constraint(equalTo: mirrorContainerView.topAnchor, constant: -16),
            mirrorReflectionImageView.leadingAnchor.constraint(equalTo: mirrorContainerView.leadingAnchor),
            mirrorReflectionImageView.trailingAnchor.constraint(equalTo: mirrorContainerView.trailingAnchor),
            mirrorReflectionImageView.bottomAnchor.constraint(equalTo: mirrorContainerView.bottomAnchor),

            clickWheelBottomConstraint,
            clickWheel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            clickWheel.widthAnchor.constraint(equalTo: view.widthAnchor, multiplier: 0.70),
            clickWheel.heightAnchor.constraint(equalTo: clickWheel.widthAnchor)
        ]

        NSLayoutConstraint.activate(portraitShellConstraints)
        NSLayoutConstraint.activate([
            videoFullscreenOverlay.topAnchor.constraint(equalTo: view.topAnchor),
            videoFullscreenOverlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            videoFullscreenOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            videoFullscreenOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor)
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

        // Wide multi-radius Gaussian backlight halo so the dim outer tail fades cleanly without dark cutoff bands
        let haloPath = UIBezierPath(roundedRect: lcdRect.insetBy(dx: 1.5, dy: 1.5), cornerRadius: 8.0)

        let layers: [(blur: CGFloat, alpha: CGFloat)] = [
            (48.0, 0.20),
            (26.0, 0.34),
            (14.0, 0.48),
            (6.0,  0.38)
        ]
        for layer in layers {
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: layer.blur, color: UIColor.white.withAlphaComponent(layer.alpha).cgColor)
            UIColor.white.setFill()
            haloPath.fill()
            ctx.restoreGState()
        }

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

        // Align horizontal feather strictly with the 14pt outer bezel margin so artwork width matches LCD + side glow seamlessly
        let sideFeatherWidth = min(w * 0.15, 14.0)
        var hColors: [CGColor] = []
        var hLocations: [CGFloat] = []
        let hSteps = 10
        for i in 0...hSteps {
            let t = CGFloat(i) / CGFloat(hSteps)
            let smooth = t * t * (3.0 - 2.0 * t)
            hColors.append(UIColor.white.withAlphaComponent(smooth).cgColor)
            hLocations.append((t * sideFeatherWidth) / w)
        }
        for i in 0...hSteps {
            let t = CGFloat(i) / CGFloat(hSteps)
            let smooth = 1.0 - (t * t * (3.0 - 2.0 * t))
            hColors.append(UIColor.white.withAlphaComponent(smooth).cgColor)
            hLocations.append((w - sideFeatherWidth + t * sideFeatherWidth) / w)
        }

        if let hGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: hColors as CFArray, locations: hLocations) {
            ctx.drawLinearGradient(
                hGrad,
                start: CGPoint(x: 0, y: h * 0.5),
                end: CGPoint(x: w, y: h * 0.5),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }

        // Fade out the top overlap behind LCD (0..36pt -> 0.0...1.0) so no upper edge line shows around LCD corners,
        // then smoothly fade downward (1.0 -> 0.0) to the middle of the Scroll Wheel
        ctx.setBlendMode(.destinationIn)
        let lcdOverlapEnd = min(0.25, 36.0 / h)
        var vColors: [CGColor] = []
        var vLocations: [CGFloat] = []
        let topSteps = 8
        for i in 0...topSteps {
            let t = CGFloat(i) / CGFloat(topSteps)
            let smooth = t * t * (3.0 - 2.0 * t)
            vColors.append(UIColor.white.withAlphaComponent(smooth).cgColor)
            vLocations.append(t * lcdOverlapEnd)
        }
        let vSteps = 20
        for i in 1...vSteps {
            let t = CGFloat(i) / CGFloat(vSteps)
            let fade = pow(max(0.0, cos(t * .pi * 0.5)), 1.55)
            vColors.append(UIColor.white.withAlphaComponent(fade).cgColor)
            vLocations.append(lcdOverlapEnd + t * (1.0 - lcdOverlapEnd))
        }

        if let vGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: vColors as CFArray, locations: vLocations) {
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
        case .obsidian:
            bodyGradient.colors = [
                UIColor(red: 0.225, green: 0.225, blue: 0.250, alpha: 1.0).cgColor,
                UIColor(red: 0.175, green: 0.175, blue: 0.200, alpha: 1.0).cgColor
            ]
        case .sandstone:
            bodyGradient.colors = [
                UIColor(red: 0.90, green: 0.85, blue: 0.76, alpha: 1.0).cgColor,
                UIColor(red: 0.80, green: 0.74, blue: 0.63, alpha: 1.0).cgColor
            ]
        case .glacier:
            bodyGradient.colors = [
                UIColor(red: 0.865, green: 0.870, blue: 0.880, alpha: 1.0).cgColor,
                UIColor(red: 0.805, green: 0.812, blue: 0.825, alpha: 1.0).cgColor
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
        let isDark = (screenView.theme == .obsidian)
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
                duration: 0.28,
                options: [.transitionCrossDissolve, .beginFromCurrentState, .allowUserInteraction]
            ) {
                self.mirrorReflectionImageView.image = reflectionImage
            }
        }

        pendingGlowWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            let glowColor = self.extractDominantColor(from: reflectionImage) ?? self.screenView.theme.highlightTop

            self.currentGlowColor = glowColor
            UIView.animate(withDuration: 0.36, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.applyGlowColors(glowColor)
            }
        }
        pendingGlowWorkItem = work
        if screenView.isCoverFlowActive && !isNowPlayingActive {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: work)
        } else {
            work.perform()
        }
    }

    private func extractDominantColor(from image: UIImage?) -> UIColor? {
        guard let image = image, let cgImage = image.cgImage else { return nil }
        if let cached = dominantColorCache.object(forKey: image) {
            return cached
        }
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
        let result: UIColor
        if avgColor.getHue(&h, saturation: &s, brightness: &b, alpha: &a) {
            result = UIColor(hue: h, saturation: min(0.78, max(s * 1.15, 0.24)), brightness: min(0.92, max(b * 1.18, 0.66)), alpha: 1.0)
        } else {
            result = avgColor
        }
        dominantColorCache.setObject(result, forKey: image)
        return result
    }

    private var isApplyingAudioRouteOverride = false
    private var lastKnownHeadsetConnected = false

    private func rawExternalHeadsetConnected() -> Bool {
        let session = AVAudioSession.sharedInstance()
        return session.currentRoute.outputs.contains { port in
            port.portType == .headphones
                || port.portType == .bluetoothA2DP
                || port.portType == .bluetoothHFP
                || port.portType == .bluetoothLE
                || port.portType == .usbAudio
        }
    }

    private func currentHeadsetConnected() -> Bool {
        if rawExternalHeadsetConnected() {
            return true
        }
        if IPodAppearancePreferences.shared.isSpeakerOutputEnabled {
            let session = AVAudioSession.sharedInstance()
            if session.availableInputs?.contains(where: { $0.portType == .headsetMic || $0.portType == .bluetoothHFP }) == true {
                return true
            }
            return lastKnownHeadsetConnected
        }
        return false
    }

    private func refreshHeadsetConnectionState(syncToLockPod: Bool) {
        let connected = currentHeadsetConnected()
        let changed = (connected != lastKnownHeadsetConnected)
        lastKnownHeadsetConnected = connected
        screenView.updateAudioOutputIcon(
            isSpeaker: IPodAppearancePreferences.shared.isSpeakerOutputEnabled,
            isHeadsetConnected: connected
        )
        if syncToLockPod && changed {
            applyAudioOutputRouting(preservePlayback: true)
            syncAppearanceToLockPod()
        }
    }

    private func applyAudioOutputRouting(preservePlayback: Bool = true) {
        let useSpeaker = IPodAppearancePreferences.shared.isSpeakerOutputEnabled && currentHeadsetConnected()
        let session = AVAudioSession.sharedInstance()
        let wasActivePlaying = preservePlayback && isPlaying
        isApplyingAudioRouteOverride = true
        do {
            if useSpeaker {
                // Use .default mode (not .voiceChat) to keep full-range music quality without voice processing.
                try session.setCategory(
                    .playAndRecord,
                    mode: .default,
                    options: [.defaultToSpeaker, .allowBluetoothA2DP, .allowAirPlay]
                )
                try session.setActive(true)
                try session.overrideOutputAudioPort(.speaker)
            } else {
                try? session.overrideOutputAudioPort(.none)
                try session.setCategory(.playback, mode: .default)
                try session.setActive(true)
            }
            if wasActivePlaying {
                if let p = player, p.rate == 0 {
                    p.play()
                }
            }
        } catch {
            print("Audio output routing error: \(error)")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.isApplyingAudioRouteOverride = false
        }
    }

    private func setupAudioSession() {
        let isInitialSetup = !hasRegisteredAudioSessionObservers
        if isInitialSetup {
            // Reset to pure .playback first on cold launch so iOS 12 reliably reports an already-plugged headset
            // and never gets stuck on a stale speaker override.
            IPodAppearancePreferences.shared.isSpeakerOutputEnabled = false
            let session = AVAudioSession.sharedInstance()
            try? session.overrideOutputAudioPort(.none)
            try? session.setCategory(.playback, mode: .default)
            try? session.setActive(true)
            lastKnownHeadsetConnected = rawExternalHeadsetConnected()
            screenView.updateAudioOutputIcon(isSpeaker: false, isHeadsetConnected: lastKnownHeadsetConnected)
            syncAppearanceToLockPod()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self = self else { return }
                let detected = self.rawExternalHeadsetConnected()
                if detected != self.lastKnownHeadsetConnected {
                    self.lastKnownHeadsetConnected = detected
                    self.screenView.updateAudioOutputIcon(
                        isSpeaker: IPodAppearancePreferences.shared.isSpeakerOutputEnabled,
                        isHeadsetConnected: detected
                    )
                    self.syncAppearanceToLockPod()
                }
            }
        } else {
            applyAudioOutputRouting(preservePlayback: false)
            refreshHeadsetConnectionState(syncToLockPod: true)
        }
        UIApplication.shared.beginReceivingRemoteControlEvents()

        if !hasRegisteredAudioSessionObservers {
            hasRegisteredAudioSessionObservers = true
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleAudioSessionInterruption(_:)),
                name: AVAudioSession.interruptionNotification,
                object: nil
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleAudioSessionRouteChange(_:)),
                name: AVAudioSession.routeChangeNotification,
                object: nil
            )
        }
    }

    @objc private func handleAudioSessionInterruption(_ notification: Notification) {
        guard let info = notification.userInfo,
              let typeRaw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else {
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            switch type {
            case .began:
                self.wasPlayingBeforeInterruption = self.isPlaying
                if self.isPlaying {
                    if let track = self.currentQueue.indices.contains(self.currentTrackIndex) ? self.currentQueue[self.currentTrackIndex] : nil,
                       track.id.hasPrefix("radio_") {
                        self.togglePlayPause()
                    } else {
                        self.player?.pause()
                        self.isPlaying = false
                        self.resetWatchdogState()
                        self.screenView.updatePlayState(isPlaying: false)
                        self.videoFullscreenOverlay.updatePlayState(isPlaying: false)
                        if let track = self.currentQueue.indices.contains(self.currentTrackIndex) ? self.currentQueue[self.currentTrackIndex] : nil {
                            let elapsed = self.player.map { CMTimeGetSeconds($0.currentTime()) } ?? 0
                            self.updateNowPlayingInfo(track: track, elapsed: elapsed.isFinite ? elapsed : 0)
                        }
                    }
                }
            case .ended:
                let optRaw = (info[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0
                let options = AVAudioSession.InterruptionOptions(rawValue: optRaw)
                let shouldResume = self.wasPlayingBeforeInterruption && options.contains(.shouldResume)
                self.wasPlayingBeforeInterruption = false
                guard shouldResume, self.player != nil, !self.isPlaying else { return }
                self.applyAudioOutputRouting(preservePlayback: false)
                self.togglePlayPause()
            @unknown default:
                break
            }
        }
    }

    @objc private func handleAudioSessionRouteChange(_ notification: Notification) {
        guard let info = notification.userInfo,
              let reasonRaw = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw) else {
            return
        }
        if isApplyingAudioRouteOverride {
            return
        }
        if reason == .newDeviceAvailable || reason == .oldDeviceUnavailable || reason == .categoryChange || reason == .override {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                if reason == .newDeviceAvailable {
                    // Always start on Headset (pure .playback) when a headset is plugged in.
                    IPodAppearancePreferences.shared.isSpeakerOutputEnabled = false
                    self.lastKnownHeadsetConnected = self.rawExternalHeadsetConnected() || self.currentHeadsetConnected()
                    self.applyAudioOutputRouting(preservePlayback: true)
                    self.screenView.updateAudioOutputIcon(isSpeaker: false, isHeadsetConnected: self.lastKnownHeadsetConnected)
                    self.syncAppearanceToLockPod()
                    return
                }
                if reason == .oldDeviceUnavailable {
                    let stillConnected = self.rawExternalHeadsetConnected()
                    if !stillConnected {
                        IPodAppearancePreferences.shared.isSpeakerOutputEnabled = false
                        self.lastKnownHeadsetConnected = false
                        self.applyAudioOutputRouting(preservePlayback: true)
                        self.screenView.updateAudioOutputIcon(isSpeaker: false, isHeadsetConnected: false)
                        self.syncAppearanceToLockPod()
                        return
                    }
                    self.lastKnownHeadsetConnected = true
                }
                self.refreshHeadsetConnectionState(syncToLockPod: true)
            }
        }
        if IPodAppearancePreferences.shared.isSpeakerOutputEnabled &&
           (reason == .newDeviceAvailable || reason == .categoryChange || reason == .override) {
            DispatchQueue.main.async { [weak self] in
                guard let self = self, IPodAppearancePreferences.shared.isSpeakerOutputEnabled else { return }
                let session = AVAudioSession.sharedInstance()
                let outputs = session.currentRoute.outputs
                let alreadySpeaker = outputs.contains(where: { $0.portType == .builtInSpeaker })
                if !alreadySpeaker {
                    try? session.overrideOutputAudioPort(.speaker)
                }
            }
            return
        }
        guard reason == .oldDeviceUnavailable else {
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.isPlaying else { return }
            if let track = self.currentQueue.indices.contains(self.currentTrackIndex) ? self.currentQueue[self.currentTrackIndex] : nil,
               track.id.hasPrefix("radio_") {
                self.togglePlayPause()
            } else {
                self.player?.pause()
                self.isPlaying = false
                self.resetWatchdogState()
                self.screenView.updatePlayState(isPlaying: false)
                self.videoFullscreenOverlay.updatePlayState(isPlaying: false)
                if let track = self.currentQueue.indices.contains(self.currentTrackIndex) ? self.currentQueue[self.currentTrackIndex] : nil {
                    let elapsed = self.player.map { CMTimeGetSeconds($0.currentTime()) } ?? 0
                    self.updateNowPlayingInfo(track: track, elapsed: elapsed.isFinite ? elapsed : 0)
                }
            }
        }
    }

    private var isLightAppIconActive: Bool {
        return UIApplication.shared.alternateIconName == "AppIconLight"
    }

    private func toggleHomeScreenAppIcon() {
        guard UIApplication.shared.supportsAlternateIcons else {
            screenView.showStatusBanner("App Icon switch unsupported")
            return
        }
        let nextIconName: String? = isLightAppIconActive ? nil : "AppIconLight"
        UIApplication.shared.setAlternateIconName(nextIconName) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                let isDarkIcon = !self.isLightAppIconActive
                self.updateSettingsSwitchRow(at: 5, title: "Dark App Icon", isOn: isDarkIcon)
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
            title: "Search Songs",
            message: "Song title, artist, or album",
            placeholder: "",
            confirmTitle: "Search",
            cancelTitle: "Cancel",
            returnKeyType: .done,
            showButtons: false,
            hintText: nil,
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
                self.screenView.showStatusBanner("No songs found for \"\(query)\"")
            }
        }
    }

    private func loadRadioCatalog(transitionDirection: Int = 0) {
        activeRadioSearchQuery = nil
        IPodRadioLibrary.shared.refreshSavedStationArtworks()
        let tracks = IPodRadioLibrary.shared.displayTracks
        let initialIndex = tracks.isEmpty ? 0 : 1
        if !menuStack.isEmpty, case .radio = menuStack[menuStack.count - 1].node {
            menuStack[menuStack.count - 1] = (.radio(pageIndex: 0), initialIndex)
        }
        renderTopMenu(restoreIndex: initialIndex, transitionDirection: transitionDirection)
    }

    private func presentRadioSearchPopup() {
        screenView.presentLCDTextInputModal(
            title: "Search Radio",
            message: "Station name, city, or genre",
            placeholder: "",
            confirmTitle: "Search",
            cancelTitle: "Cancel",
            returnKeyType: .done,
            showButtons: false,
            hintText: nil,
            onConfirm: { [weak self] raw in
                let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !query.isEmpty else { return }
                self?.performRadioSearch(query: query)
            }
        )
    }

    private func performRadioSearch(query: String) {
        activeRadioSearchQuery = query
        screenView.showCoverFlowLoading(title: query, loadingText: "Searching radio...")
        IPodRadioLibrary.shared.searchStations(query: query) { [weak self] found in
            guard let self = self else { return }
            guard let top = self.menuStack.last, case .radio = top.node, !self.isNowPlayingActive else {
                return
            }
            let tracks = IPodRadioLibrary.shared.displayTracks
            let initialIndex = tracks.isEmpty ? 0 : 1
            self.menuStack[self.menuStack.count - 1] = (.radio(pageIndex: 0), initialIndex)
            self.renderTopMenu(restoreIndex: initialIndex)
            if !found && !IPodRadioLibrary.shared.lastFetchWasNetworkError {
                self.screenView.showStatusBanner("No stations found for \"\(query)\"")
            }
        }
    }

    private func loadPodcastsCatalog(discoverRandom: Bool = false, transitionDirection: Int = 0) {
        activePodcastSearchQuery = nil
        if discoverRandom {
            screenView.showCoverFlowLoading(title: "Browse", loadingText: "Loading Podcasts", transitionDirection: transitionDirection)
            IPodPodcastLibrary.shared.discoverRecommendedShows { [weak self] found in
                guard let self = self,
                      let top = self.menuStack.last,
                      case .podcasts = top.node,
                      !self.isNowPlayingActive else { return }
                let tracks = IPodPodcastLibrary.shared.displayShowTracks
                let idx = tracks.isEmpty ? 0 : 1
                self.menuStack[self.menuStack.count - 1] = (.podcasts, idx)
                self.renderTopMenu(restoreIndex: idx)
                if !found && !IPodPodcastLibrary.shared.lastFetchWasNetworkError {
                    self.screenView.showStatusBanner("No recommendations found")
                }
            }
            return
        }
        _ = IPodPodcastLibrary.shared.restoreMainCatalogAfterSearch()
        let tracks = IPodPodcastLibrary.shared.displayShowTracks
        let initialIndex = tracks.isEmpty ? 0 : 1
        if !menuStack.isEmpty, case .podcasts = menuStack[menuStack.count - 1].node {
            menuStack[menuStack.count - 1] = (.podcasts, initialIndex)
        }
        renderTopMenu(restoreIndex: initialIndex, transitionDirection: transitionDirection)
    }

    private func presentPodcastSearchPopup() {
        screenView.presentLCDTextInputModal(
            title: "Search Podcasts",
            message: "Podcast title or creator",
            placeholder: "",
            confirmTitle: "Search",
            cancelTitle: "Cancel",
            returnKeyType: .done,
            showButtons: false,
            hintText: nil,
            onConfirm: { [weak self] raw in
                let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !query.isEmpty else { return }
                self?.performPodcastSearch(query: query)
            }
        )
    }

    private func performPodcastSearch(query: String) {
        activePodcastSearchQuery = query
        screenView.showCoverFlowLoading(title: query, loadingText: "Searching podcasts...")
        IPodPodcastLibrary.shared.searchPodcasts(query: query) { [weak self] found in
            guard let self = self else { return }
            guard let top = self.menuStack.last, case .podcasts = top.node, !self.isNowPlayingActive else {
                return
            }
            let tracks = IPodPodcastLibrary.shared.displayShowTracks
            let initialIndex = tracks.isEmpty ? 0 : 1
            self.menuStack[self.menuStack.count - 1] = (.podcasts, initialIndex)
            self.renderTopMenu(restoreIndex: initialIndex)
            if !found && !IPodPodcastLibrary.shared.lastFetchWasNetworkError {
                self.screenView.showStatusBanner("No podcasts found for \"\(query)\"")
            }
        }
    }

    private func loadPodcastEpisodes(for show: IPodPodcastShow, forceRefresh: Bool = false, transitionDirection: Int = 0) {
        if !forceRefresh {
            let cached = IPodPodcastLibrary.shared.cachedEpisodeTracks(for: show)
            if !cached.isEmpty {
                renderTopMenu(restoreIndex: 0, transitionDirection: transitionDirection)
                return
            }
        }
        screenView.showCoverFlowLoading(title: show.title, loadingText: "Loading Episodes...", transitionDirection: transitionDirection)
        IPodPodcastLibrary.shared.fetchEpisodes(for: show, forceRefresh: forceRefresh) { [weak self] _, found in
            guard let self = self,
                  let top = self.menuStack.last,
                  case .podcastEpisodes(let activeShow) = top.node,
                  activeShow.id == show.id,
                  !self.isNowPlayingActive else {
                return
            }
            self.menuStack[self.menuStack.count - 1] = (.podcastEpisodes(show), 0)
            self.renderTopMenu(restoreIndex: 0)
            if !found && !IPodPodcastLibrary.shared.lastFetchWasNetworkError {
                self.screenView.showStatusBanner("No episodes found")
            }
        }
    }

    private func saveCurrentPodcastProgressIfNeeded() {
        guard let player = player,
              currentQueue.indices.contains(currentTrackIndex) else { return }
        let track = currentQueue[currentTrackIndex]
        guard IPodPodcastLibrary.isEpisodeTrackId(track.id) else { return }
        let elapsed = CMTimeGetSeconds(player.currentTime())
        let itemDur = CMTimeGetSeconds(player.currentItem?.duration ?? .invalid)
        let dur = (itemDur.isFinite && itemDur > 0) ? itemDur : track.duration
        if elapsed.isFinite && elapsed >= 0 {
            IPodPodcastLibrary.shared.saveProgress(seconds: elapsed, duration: dur, forEpisodeTrackId: track.id)
        }
    }

    private func loadVideosCatalog(showLoading: Bool = true, isManualRefresh: Bool = false, transitionDirection: Int = 0) {
        activeVideoSearchQuery = nil
        if showLoading {
            screenView.showCoverFlowLoading(title: "Videos", loadingText: "Loading Videos", isVideoMode: true, transitionDirection: transitionDirection)
        }
        IPodVideoLibrary.shared.refreshFeed(isManualRefresh: isManualRefresh) { [weak self] _ in
            guard let self = self else { return }
            guard let top = self.menuStack.last, case .videos = top.node, !self.isNowPlayingActive else {
                return
            }
            let tracks = IPodVideoLibrary.shared.displayTracks
            let initialIndex = tracks.isEmpty ? 0 : 1
            self.menuStack[self.menuStack.count - 1] = (.videos(pageIndex: 0), initialIndex)
            self.renderTopMenu(restoreIndex: initialIndex)
            self.view.setNeedsLayout()
            self.view.layoutIfNeeded()
        }
    }

    private func refreshVideosList() {
        loadVideosCatalog(showLoading: true, isManualRefresh: true)
    }

    private func presentVideoSearchPopup() {
        screenView.presentLCDTextInputModal(
            title: "Search Videos",
            message: "Video title or channel name",
            placeholder: "",
            confirmTitle: "Search",
            cancelTitle: "Cancel",
            returnKeyType: .done,
            showButtons: false,
            hintText: nil,
            onConfirm: { [weak self] raw in
                let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !query.isEmpty else { return }
                self?.performVideoSearch(query: query)
            }
        )
    }

    private func performVideoSearch(query: String) {
        activeVideoSearchQuery = query
        screenView.showCoverFlowLoading(title: query, loadingText: "Searching videos...", isVideoMode: true)
        IPodVideoLibrary.shared.searchVideos(query: query) { [weak self] found in
            guard let self = self else { return }
            guard let top = self.menuStack.last, case .videos = top.node, !self.isNowPlayingActive else {
                return
            }
            let tracks = IPodVideoLibrary.shared.displayTracks
            let initialIndex = tracks.isEmpty ? 0 : 1
            self.menuStack[self.menuStack.count - 1] = (.videos(pageIndex: 0), initialIndex)
            self.renderTopMenu(restoreIndex: initialIndex)
            if !found && !IPodVideoLibrary.shared.lastFetchWasNetworkError {
                self.screenView.showStatusBanner("No videos found for \"\(query)\"")
            }
        }
    }

    private func triggerShuffleLocalSongs(tracks: [IPodTrack], sourcePlaylistId: String? = nil) {
        guard !tracks.isEmpty else { return }
        var shuffled = tracks.shuffled()
        if currentQueue.indices.contains(currentTrackIndex), shuffled.count > 1 {
            let activeId = currentQueue[currentTrackIndex].id
            if let first = shuffled.first, first.id == activeId {
                shuffled.swapAt(0, Int.random(in: 1..<shuffled.count))
            }
        }
        isShuffleActive = false
        startQueue(tracks: shuffled, at: 0, useRelatedOrder: false, sourcePlaylistId: sourcePlaylistId)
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
        activeQueuePlaylistId = nil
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
        let isVideoSeed = IPodVideoLibrary.isVideoTrackId(seedTrack.id)
        let fetchLimit = replaceUpcoming ? max(1, 25 - currentQueue.count) : 25

        let handleFetchedRecommendations: ([IPodTrack]) -> Void = { [weak self] recs in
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
                if isVideoSeed {
                    let existingVideoIds = Set(self.currentQueue.map { IPodVideoLibrary.videoId(fromTrackId: $0.id) })
                    let excludeIds = replaceUpcoming ? Set<String>() : existingVideoIds
                    let fallbackRelated = IPodVideoLibrary.shared.buildRelatedQueue(startingWith: seedTrack)
                        .dropFirst()
                        .filter { track in
                            guard !replaceUpcoming else { return true }
                            return !excludeIds.contains(IPodVideoLibrary.videoId(fromTrackId: track.id))
                        }
                        .prefix(fetchLimit)
                    chosenRecs = Array(fallbackRelated)
                } else {
                    let existingVideoIds = Set(self.currentQueue.compactMap { IPodStreamingLibrary.shared.videoId(for: $0) })
                    let excludeIds = replaceUpcoming ? Set<String>() : existingVideoIds
                    let fallbackRelated = IPodStreamingLibrary.shared.buildRelatedQueue(
                        startingWith: seedTrack,
                        in: IPodStreamingLibrary.shared.allStreamingTracks
                    ).dropFirst().filter {
                        guard !replaceUpcoming, let vid = IPodStreamingLibrary.shared.videoId(for: $0) else { return true }
                        return !excludeIds.contains(vid)
                    }.prefix(fetchLimit)
                    chosenRecs = Array(fallbackRelated)
                }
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
                self.shouldRecordCurrentVideoAsFavorite = false
                self.playTrack(at: self.currentTrackIndex, transitionDirection: 1)
            }
        }

        if isVideoSeed {
            let existingVideoIds = Set(currentQueue.map { IPodVideoLibrary.videoId(fromTrackId: $0.id) })
            let excludeIds: Set<String> = replaceUpcoming ? [] : existingVideoIds
            IPodVideoLibrary.shared.fetchRelatedRecommendations(
                for: seedTrack,
                excludeVideoIds: excludeIds,
                limit: fetchLimit,
                completion: handleFetchedRecommendations
            )
        } else {
            let existingVideoIds = Set(currentQueue.compactMap { IPodStreamingLibrary.shared.videoId(for: $0) })
            let excludeIds: Set<String> = replaceUpcoming ? [] : existingVideoIds
            IPodStreamingLibrary.shared.fetchRecommendations(
                for: seedTrack,
                excludeVideoIds: excludeIds,
                limit: fetchLimit,
                completion: handleFetchedRecommendations
            )
        }
    }

    // MARK: - Menu Navigation Engine
    private var hasActivePlaybackSession: Bool {
        return !currentQueue.isEmpty && currentQueue.indices.contains(currentTrackIndex) && player != nil
    }

    private func rootMenuEntries() -> [(action: IPodRootMenuAction, row: IPodMenuRow)] {
        return [
            (.offlineMusic, IPodMenuRow(title: "Library", hasSubmenu: true)),
            (.streaming, IPodMenuRow(title: "Streaming", hasSubmenu: true)),
            (.videos, IPodMenuRow(title: "Videos", hasSubmenu: true)),
            (.radio, IPodMenuRow(title: "Radio", hasSubmenu: true)),
            (.podcasts, IPodMenuRow(title: "Podcasts", hasSubmenu: true))
        ]
    }

    private func rows(for node: IPodMenuNode) -> (title: String, items: [IPodMenuRow]) {
        switch node {
        case .root:
            return ("iPod", rootMenuEntries().map { $0.row })

        case .music:
            return ("Library", [
                IPodMenuRow(title: "Playlists", hasSubmenu: true),
                IPodMenuRow(title: "Songs", hasSubmenu: true)
            ])

        case .streamingSongs(let pageIndex):
            let pageData = IPodStreamingLibrary.shared.tracksPage(pageIndex: pageIndex)
            return ("Streaming", pageData.tracks.map { IPodMenuRow(title: $0.title, hasSubmenu: false) })

        case .videos:
            return ("Videos", [])

        case .radio:
            return ("Radio", [])

        case .podcasts:
            return ("Podcasts", [])

        case .podcastEpisodes(let show):
            return (show.title, [])

        case .playlists:
            return ("Playlists", [])

        case .playlistTracks(let group):
            return (group.name, [])

        case .playlistSongPicker(let playlistId):
            let name = IPodMusicLibrary.shared.playlist(withId: playlistId)?.name ?? "Select Songs"
            return (name, [])

        case .allSongs:
            let songs = IPodMusicLibrary.shared.allTracks
            if songs.isEmpty {
                return ("Songs", [IPodMenuRow(title: "Sync music to Music/Documents", hasSubmenu: false)])
            }
            return ("Songs", songs.map { IPodMenuRow(title: $0.title, hasSubmenu: false) })

        case .settings:
            let prefs = IPodAppearancePreferences.shared
            return ("Settings", [
                IPodMenuRow(
                    title: "Appearance",
                    hasSubmenu: false,
                    valueBadge: screenView.theme.displayName
                ),
                IPodMenuRow(
                    title: "Tint Color",
                    hasSubmenu: false,
                    valueBadge: prefs.tintDisplayName,
                    badgeDotColor: screenView.theme.highlightTop
                ),
                IPodMenuRow(
                    title: "Ambient Glow",
                    hasSubmenu: false,
                    valueBadge: isAmbientGlowEnabled ? "ON" : "OFF",
                    isPositiveToggle: isAmbientGlowEnabled
                ),
                IPodMenuRow(
                    title: "Click Sound",
                    hasSubmenu: false,
                    valueBadge: prefs.isClickSoundEnabled ? "ON" : "OFF",
                    isPositiveToggle: prefs.isClickSoundEnabled
                ),
                IPodMenuRow(
                    title: "Haptics",
                    hasSubmenu: false,
                    valueBadge: prefs.isHapticsEnabled ? "ON" : "OFF",
                    isPositiveToggle: prefs.isHapticsEnabled
                ),
                IPodMenuRow(
                    title: "Dark App Icon",
                    hasSubmenu: false,
                    valueBadge: !isLightAppIconActive ? "ON" : "OFF",
                    isPositiveToggle: !isLightAppIconActive
                )
            ])
        }
    }

    private func updateIdleTimerForLyrics() {
        let isVideoDisplayAwake: Bool
        if currentQueue.indices.contains(currentTrackIndex),
           IPodVideoLibrary.isVideoTrackId(currentQueue[currentTrackIndex].id) {
            isVideoDisplayAwake = ((isNowPlayingActive || isLandscapeVideoFullscreen) && !isVideoAudioOnlyMode && !didAutoEnterAudioOnlyForScreenLock)
        } else {
            isVideoDisplayAwake = false
        }
        let keepAwake = (isNowPlayingActive && (nowPlayingBarMode == .lyrics) && !didAutoEnterAudioOnlyForScreenLock) || isVideoDisplayAwake
        if UIApplication.shared.isIdleTimerDisabled != keepAwake {
            UIApplication.shared.isIdleTimerDisabled = keepAwake
        }
    }

    private func renderTopMenu(restoreIndex: Int, animateFromNowPlaying: Bool = false, transitionDirection: Int = 0) {
        guard let top = menuStack.last else { return }
        trackChangeSequenceToken &+= 1
        isNowPlayingActive = false
        // Keep portraitVideoLayer.player attached while hidden when returning to a menu during active video playback
        // so returning to Now Playing never tears down/re-binds the hardware video decoder (prevents A/V stutter).
        if isVideoAudioOnlyMode || !hasActivePlaybackSession {
            screenView.portraitVideoLayer.player = nil
        } else if let cur = currentQueue.indices.contains(currentTrackIndex) ? currentQueue[currentTrackIndex] : nil,
                  !IPodVideoLibrary.isVideoTrackId(cur.id) {
            screenView.portraitVideoLayer.player = nil
        }
        updateIdleTimerForLyrics()

        if case .allSongs = top.node {
            let songs = IPodMusicLibrary.shared.allTracks
            screenView.showSongsCoverFlow(
                title: "Songs",
                tracks: songs,
                selectedIndex: restoreIndex,
                animateFromNowPlaying: animateFromNowPlaying,
                showStreamingRefresh: false,
                showPlaylistsCard: isPlaylistsMenuEnabled,
                transitionDirection: transitionDirection
            )
            return
        }

        if case .videos = top.node {
            let isSearching = (activeVideoSearchQuery != nil)
            let baseTitle = activeVideoSearchQuery ?? "Videos"
            if IPodVideoLibrary.shared.isFetchingVideos {
                screenView.showCoverFlowLoading(
                    title: baseTitle,
                    loadingText: isSearching ? "Searching videos..." : "Loading Videos",
                    isVideoMode: true,
                    transitionDirection: transitionDirection
                )
                return
            }
            let tracks = IPodVideoLibrary.shared.displayTracks
            if tracks.isEmpty && IPodVideoLibrary.shared.lastFetchWasNetworkError {
                screenView.showCoverFlowNoInternet(title: baseTitle, isVideoMode: true, transitionDirection: transitionDirection)
                return
            }
            if !isSearching && !tracks.isEmpty {
                IPodVideoLibrary.shared.recordCurrentFeedImpressionsIfNeeded()
            }
            screenView.showSongsCoverFlow(
                title: baseTitle,
                tracks: tracks,
                selectedIndex: restoreIndex,
                animateFromNowPlaying: animateFromNowPlaying,
                showStreamingRefresh: true,
                showTrailingRefresh: true,
                searchQuery: activeVideoSearchQuery,
                searchSubtitle: "Video title or channel name",
                refreshSubtitle: isSearching ? "Reload video results" : "Reload video recommendations",
                emptyTitle: "No Videos",
                emptySubtitle: "Tap Refresh or Search",
                isVideoMode: true,
                videoPublishedBadges: IPodVideoLibrary.shared.displayPublishedBadges,
                transitionDirection: transitionDirection
            )
            return
        }

        if case .radio = top.node {
            let isSearching = (activeRadioSearchQuery != nil)
            let baseTitle = activeRadioSearchQuery ?? "Radio"
            if isSearching && IPodRadioLibrary.shared.isFetchingStations {
                screenView.showCoverFlowLoading(title: baseTitle, loadingText: "Searching radio...", transitionDirection: transitionDirection)
                return
            }
            let tracks = IPodRadioLibrary.shared.displayTracks
            if isSearching && tracks.isEmpty && IPodRadioLibrary.shared.lastFetchWasNetworkError {
                screenView.showCoverFlowNoInternet(title: baseTitle, transitionDirection: transitionDirection)
                return
            }
            let pinnedIds = isSearching ? Set(IPodRadioLibrary.shared.savedStations.map { "radio_\($0.stationuuid)" }) : []
            screenView.showSongsCoverFlow(
                title: baseTitle,
                tracks: tracks,
                selectedIndex: restoreIndex,
                animateFromNowPlaying: animateFromNowPlaying,
                showStreamingRefresh: true,
                showTrailingRefresh: isSearching,
                searchQuery: activeRadioSearchQuery,
                searchSubtitle: "Station name, city, or genre",
                refreshSubtitle: "Reload radio results",
                pinnedTrackIds: pinnedIds,
                showPinnedCheckmark: isSearching,
                emptyTitle: "No Radio Stations",
                emptySubtitle: "Tap Search to find stations",
                transitionDirection: transitionDirection
            )
            return
        }

        if case .podcasts = top.node {
            let isSearching = (activePodcastSearchQuery != nil)
            let isDiscovering = !isSearching && IPodPodcastLibrary.shared.isShowingDiscovery
            let baseTitle = activePodcastSearchQuery ?? (isDiscovering ? "Browse" : "Podcasts")
            if IPodPodcastLibrary.shared.isFetchingShows {
                screenView.showCoverFlowLoading(title: baseTitle, loadingText: isSearching ? "Searching podcasts..." : "Loading Podcasts", transitionDirection: transitionDirection)
                return
            }
            let tracks = IPodPodcastLibrary.shared.displayShowTracks
            if (isSearching || isDiscovering) && tracks.isEmpty && IPodPodcastLibrary.shared.lastFetchWasNetworkError {
                screenView.showCoverFlowNoInternet(title: baseTitle, transitionDirection: transitionDirection)
                return
            }
            let pinnedIds = (isSearching || isDiscovering) ? Set(IPodPodcastLibrary.shared.savedShows.map { "podshow_\($0.id)" }) : []
            let isBrowseHome = (!isSearching && !isDiscovering)
            screenView.showSongsCoverFlow(
                title: baseTitle,
                tracks: tracks,
                selectedIndex: restoreIndex,
                animateFromNowPlaying: false,
                showStreamingRefresh: true,
                showTrailingRefresh: !isBrowseHome,
                searchQuery: activePodcastSearchQuery,
                searchSubtitle: isBrowseHome ? "Discover recommended podcasts" : "Podcast title or creator",
                refreshTitle: "Refresh",
                refreshSubtitle: isSearching ? "Reload podcast results" : "More recommended podcasts",
                refreshUseBrowseIcon: false,
                leadingIsBrowse: isBrowseHome,
                pinnedTrackIds: pinnedIds,
                showPinnedCheckmark: isSearching || isDiscovering,
                emptyTitle: "No Podcasts",
                emptySubtitle: isBrowseHome ? "Tap Browse to discover" : "Tap Search or Refresh",
                transitionDirection: transitionDirection
            )
            return
        }

        if case .podcastEpisodes(let show) = top.node {
            if IPodPodcastLibrary.shared.isFetchingEpisodes {
                screenView.showCoverFlowLoading(title: show.title, loadingText: "Loading Episodes...", transitionDirection: transitionDirection)
                return
            }
            let episodes = IPodPodcastLibrary.shared.cachedEpisodeTracks(for: show)
            if episodes.isEmpty && IPodPodcastLibrary.shared.lastFetchWasNetworkError {
                screenView.showCoverFlowNoInternet(title: show.title, transitionDirection: transitionDirection)
                return
            }
            screenView.showSongsCoverFlow(
                title: show.title,
                tracks: episodes,
                selectedIndex: restoreIndex,
                animateFromNowPlaying: animateFromNowPlaying,
                showStreamingRefresh: false,
                isPickerMode: false,
                emptyTitle: "No Episodes",
                emptySubtitle: "Try refreshing podcast feed",
                transitionDirection: transitionDirection
            )
            return
        }

        if case .playlists = top.node {
            let pls = IPodMusicLibrary.shared.playlists
            screenView.showPlaylistsCoverFlow(
                title: "Playlists",
                playlists: pls,
                selectedIndex: restoreIndex,
                transitionDirection: transitionDirection
            )
            return
        }

        if case .playlistTracks(let group) = top.node {
            let latestGroup = IPodMusicLibrary.shared.playlist(withId: group.id) ?? group
            screenView.showSongsCoverFlow(
                title: latestGroup.name,
                tracks: latestGroup.tracks,
                selectedIndex: restoreIndex,
                animateFromNowPlaying: animateFromNowPlaying,
                showStreamingRefresh: false,
                isPickerMode: false,
                emptyTitle: "No Songs",
                emptySubtitle: "Hold Menu to add songs",
                transitionDirection: transitionDirection
            )
            return
        }

        if case .playlistSongPicker(let playlistId) = top.node {
            let songs = IPodMusicLibrary.shared.allTracks
            let group = IPodMusicLibrary.shared.playlist(withId: playlistId)
            let selectedIds = Set((group?.tracks ?? []).map { $0.id })
            screenView.showSongsCoverFlow(
                title: "Add Songs",
                tracks: songs,
                selectedIndex: restoreIndex,
                animateFromNowPlaying: false,
                showStreamingRefresh: false,
                isPickerMode: true,
                pickerSelectedTrackIds: selectedIds,
                emptyTitle: "No Songs",
                emptySubtitle: "Sync music to Library/Documents",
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
        let initialIndex: Int
        switch node {
        case .playlists:
            initialIndex = IPodMusicLibrary.shared.playlists.isEmpty ? 0 : 1
        case .allSongs:
            initialIndex = (isPlaylistsMenuEnabled && !IPodMusicLibrary.shared.allTracks.isEmpty) ? 1 : 0
        case .videos:
            initialIndex = 0
        case .radio:
            activeRadioSearchQuery = nil
            _ = IPodRadioLibrary.shared.restoreMainCatalogAfterSearch()
            initialIndex = IPodRadioLibrary.shared.hasSavedStations ? 1 : 0
        case .podcasts:
            activePodcastSearchQuery = nil
            _ = IPodPodcastLibrary.shared.restoreMainCatalogAfterSearch()
            initialIndex = IPodPodcastLibrary.shared.savedShows.isEmpty ? 0 : 1
        case .podcastEpisodes:
            initialIndex = 0
        default:
            initialIndex = 0
        }
        menuStack.append((node, initialIndex))
        if case .streamingSongs = node {
            loadStreamingCatalog(showLoading: true, transitionDirection: 1)
            return
        }
        if case .videos = node {
            loadVideosCatalog(showLoading: true, transitionDirection: 1)
            return
        }
        if case .podcastEpisodes(let show) = node {
            loadPodcastEpisodes(for: show, forceRefresh: false, transitionDirection: 1)
            return
        }
        renderTopMenu(restoreIndex: initialIndex, transitionDirection: 1)
    }

    // MARK: - Create & Customize Playlists
    private func presentCreatePlaylistDialog() {
        screenView.presentLCDTextInputModal(
            title: "New Playlist",
            message: "Playlist name:",
            placeholder: "",
            confirmTitle: "Create",
            cancelTitle: "Cancel",
            returnKeyType: .done,
            showButtons: false,
            hintText: nil,
            onConfirm: { [weak self] raw in
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                IPodMusicLibrary.shared.createPlaylist(name: trimmed) { created in
                    guard let self = self else { return }
                    let targetIdx: Int
                    if let created = created,
                       let plsIdx = IPodMusicLibrary.shared.playlists.firstIndex(where: { $0.id == created.id }) {
                        targetIdx = plsIdx + 1
                    } else {
                        targetIdx = 1
                    }
                    if !self.menuStack.isEmpty, case .playlists = self.menuStack[self.menuStack.count - 1].node {
                        self.menuStack[self.menuStack.count - 1].selectedIndex = targetIdx
                        self.renderTopMenu(restoreIndex: targetIdx)
                    }
                    self.screenView.showStatusBanner("Playlist created")
                }
            }
        )
    }

    private func presentPlaylistCoverOptions(for group: IPodPlaylistGroup) {
        let latestGroup = IPodMusicLibrary.shared.playlist(withId: group.id) ?? group
        pendingCoverEditPlaylistId = latestGroup.id
        let currentArt = latestGroup.coverImage ?? latestGroup.tracks.first?.artworkImage
        screenView.presentPlaylistCoverModal(
            playlistName: latestGroup.name,
            artwork: currentArt,
            onSelectColor: { [weak self] preset in
                guard let self = self else { return }
                let updatedImg = IPodMusicLibrary.shared.setPlaylistCoverColor(playlistId: latestGroup.id, preset: preset)
                self.screenView.updatePlaylistCoverModalPreview(updatedImg)
                self.screenView.updateCoverPlaylistArtwork(playlistId: latestGroup.id, image: updatedImg)
                self.screenView.showStatusBanner("Cover updated")
            },
            onPickPhoto: { [weak self] in
                self?.presentPlaylistPhotoLibraryPicker()
            },
            onRenamePlaylist: { [weak self] in
                self?.presentRenamePlaylistDialog(forPlaylistId: latestGroup.id)
            },
            onClose: { [weak self] in
                self?.pendingCoverEditPlaylistId = nil
            }
        )
    }

    private func presentRenamePlaylistDialog(forPlaylistId playlistId: String) {
        let currentName = IPodMusicLibrary.shared.playlist(withId: playlistId)?.name ?? ""
        screenView.presentLCDTextInputModal(
            title: "Rename Playlist",
            message: "Playlist name:",
            placeholder: "",
            initialText: currentName,
            confirmTitle: "Save",
            cancelTitle: "Cancel",
            returnKeyType: .done,
            showButtons: false,
            hintText: nil,
            onConfirm: { [weak self] raw in
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty,
                      let self = self,
                      let updated = IPodMusicLibrary.shared.renamePlaylist(id: playlistId, to: trimmed) else {
                    return
                }
                self.screenView.updatePlaylistCoverModalName(updated.name, artwork: updated.coverImage)
                self.screenView.updateCoverPlaylistArtwork(playlistId: playlistId, image: updated.coverImage, name: updated.name)
                self.screenView.showStatusBanner("Playlist renamed")
            }
        )
    }

    private func presentPlaylistPhotoLibraryPicker() {
        guard UIImagePickerController.isSourceTypeAvailable(.photoLibrary) else {
            screenView.showStatusBanner("Photo library unavailable")
            return
        }
        let picker = UIImagePickerController()
        picker.sourceType = .photoLibrary
        picker.allowsEditing = true
        picker.delegate = self
        present(picker, animated: true)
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
                let activeId = currentQueue.indices.contains(currentTrackIndex) ? currentQueue[currentTrackIndex].id : ""
                let stepSeconds: Double
                if IPodPodcastLibrary.isEpisodeTrackId(activeId) {
                    stepSeconds = 15.0
                } else if IPodVideoLibrary.isVideoTrackId(activeId) {
                    stepSeconds = 5.0
                } else {
                    stepSeconds = 1.0
                }
                seekBy(seconds: Double(steps) * stepSeconds)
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
                let offset = isPlaylistsMenuEnabled ? 1 : 0
                activeIndex = matchedSongIdx + offset
                menuStack[menuStack.count - 1].selectedIndex = activeIndex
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
            } else if let top = menuStack.last, case .videos = top.node,
                      currentQueue.indices.contains(currentTrackIndex) {
                let currentTrack = currentQueue[currentTrackIndex]
                let prevSelectedItem = menuStack.last?.selectedIndex ?? 1
                let preferredCatalogIdx = max(0, prevSelectedItem - 1) + 1
                let matchedVideoIdx = IPodVideoLibrary.shared.ensureVideoTrackInCatalog(
                    currentTrack,
                    preferredIndex: preferredCatalogIdx
                )
                activeIndex = matchedVideoIdx + 1
                menuStack[menuStack.count - 1].selectedIndex = activeIndex
            } else if let top = menuStack.last, case .radio = top.node,
                      currentQueue.indices.contains(currentTrackIndex),
                      let matchedRadioIdx = IPodRadioLibrary.shared.displayTracks.firstIndex(where: { $0.id == currentQueue[currentTrackIndex].id }) {
                activeIndex = matchedRadioIdx + 1
                menuStack[menuStack.count - 1].selectedIndex = activeIndex
            } else if let top = menuStack.last, case .podcastEpisodes(let show) = top.node,
                      currentQueue.indices.contains(currentTrackIndex),
                      let matchedEpIdx = IPodPodcastLibrary.shared.cachedEpisodeTracks(for: show).firstIndex(where: { $0.id == currentQueue[currentTrackIndex].id }) {
                activeIndex = matchedEpIdx
                menuStack[menuStack.count - 1].selectedIndex = activeIndex
            } else {
                activeIndex = menuStack.last?.selectedIndex ?? 0
            }
            renderTopMenu(restoreIndex: activeIndex, animateFromNowPlaying: true)
            return
        }
        if let top = menuStack.last, case .streamingSongs = top.node,
           let query = activeStreamingSearchQuery, !query.isEmpty {
            activeStreamingSearchQuery = nil
            if IPodStreamingLibrary.shared.restoreMainCatalogAfterSearch() {
                menuStack[menuStack.count - 1] = (.streamingSongs(pageIndex: 0), 1)
                renderTopMenu(restoreIndex: 1, transitionDirection: -1)
            } else {
                menuStack[menuStack.count - 1] = (.streamingSongs(pageIndex: 0), 0)
                loadStreamingCatalog(showLoading: true, transitionDirection: -1)
            }
            return
        }
        if let top = menuStack.last, case .videos = top.node,
           let query = activeVideoSearchQuery, !query.isEmpty {
            activeVideoSearchQuery = nil
            if IPodVideoLibrary.shared.restoreMainCatalogAfterSearch() {
                menuStack[menuStack.count - 1] = (.videos(pageIndex: 0), 1)
                renderTopMenu(restoreIndex: 1, transitionDirection: -1)
            } else {
                menuStack[menuStack.count - 1] = (.videos(pageIndex: 0), 0)
                loadVideosCatalog(showLoading: true, transitionDirection: -1)
            }
            return
        }
        if let top = menuStack.last, case .radio = top.node,
           let query = activeRadioSearchQuery, !query.isEmpty {
            loadRadioCatalog(transitionDirection: -1)
            return
        }
        if let top = menuStack.last, case .podcasts = top.node,
           ((activePodcastSearchQuery?.isEmpty == false) || IPodPodcastLibrary.shared.isShowingDiscovery) {
            loadPodcastsCatalog(discoverRandom: false, transitionDirection: -1)
            return
        }
        if menuStack.count > 1 {
            let popped = menuStack.removeLast()
            if case .playlistSongPicker = popped.node {
                refreshPlaylistNodesInMenuStack()
            }
            var prevIndex = menuStack.last?.selectedIndex ?? 0
            if let top = menuStack.last, case .root = top.node {
                let entries = rootMenuEntries()
                let isPoppingSettings: Bool = {
                    if case .settings = popped.node { return true }
                    return false
                }()
                if !isPoppingSettings,
                   let action = lastSelectedRootAction,
                   let mappedIdx = entries.firstIndex(where: { $0.action == action }) {
                    prevIndex = mappedIdx
                } else {
                    prevIndex = min(max(0, prevIndex), max(0, entries.count - 1))
                }
                menuStack[menuStack.count - 1].selectedIndex = prevIndex
            }
            renderTopMenu(restoreIndex: prevIndex, transitionDirection: -1)
        }
    }

    func clickWheelDidLongPressMenu() {
        screenView.dismissBootOverlayImmediatelyIfNeeded()
        guard !screenView.isModalPresented, !isWheelTimerMode else { return }
        pendingWheelSeekTarget = nil

        if isNowPlayingActive, currentQueue.indices.contains(currentTrackIndex) {
            let track = currentQueue[currentTrackIndex]
            if IPodVideoLibrary.isVideoTrackId(track.id) {
                IPodAppearancePreferences.shared.triggerHapticIfEnabled(style: .medium)
                if !currentHeadsetConnected() {
                    if isVideoAudioOnlyMode {
                        handleNowPlayingVideoAudioOnlyHoldMenu(for: track)
                    } else {
                        handleNowPlayingSwitchToAudioOnlyRequest()
                    }
                    return
                }
                let modeAction = IPodLCDModalAction(
                    title: isVideoAudioOnlyMode ? "Video" : "Audio Only",
                    style: .primary,
                    iconKind: isVideoAudioOnlyMode ? .speaker : .headphones
                ) { [weak self] _ in
                    guard let self = self else { return }
                    if self.isVideoAudioOnlyMode {
                        self.switchVideoToAudioOnlyMode(false)
                    } else {
                        self.switchVideoToAudioOnlyMode(true)
                    }
                }
                let outputAction = makeAudioOutputModalAction()
                screenView.presentLCDActionTilesModal(
                    actions: [modeAction, outputAction],
                    defaultFocusIndex: 0,
                    onCancel: nil
                )
                return
            }
            if track.id.hasPrefix("innertube_") {
                handleNowPlayingStreamingHoldMenu(for: track)
                return
            }
            if track.id.hasPrefix("radio_") {
                if !currentHeadsetConnected() {
                    if IPodRadioLibrary.shared.isSaved(trackId: track.id) {
                        handleNowPlayingRadioDeleteRequest(for: track)
                    }
                    return
                }
                IPodAppearancePreferences.shared.triggerHapticIfEnabled(style: .medium)
                screenView.setNowPlayingArtworkPressed(true, animated: true)
                var actions: [IPodLCDModalAction] = [makeAudioOutputModalAction()]
                if IPodRadioLibrary.shared.isSaved(trackId: track.id) {
                    actions.append(IPodLCDModalAction(title: "Delete", style: .destructive, iconKind: .trash) { [weak self] _ in
                        self?.handleNowPlayingRadioDeleteRequest(for: track)
                    })
                }
                screenView.presentLCDActionTilesModal(
                    actions: actions,
                    defaultFocusIndex: 0,
                    onCancel: { [weak self] in
                        self?.screenView.setNowPlayingArtworkPressed(false, animated: true)
                    }
                )
                return
            } else {
                IPodAppearancePreferences.shared.triggerHapticIfEnabled(style: .medium)
                screenView.setNowPlayingArtworkPressed(true, animated: true)
                if !currentHeadsetConnected() {
                    handleNowPlayingArtworkDeleteRequest(for: track)
                    return
                }
                let outputAction = makeAudioOutputModalAction()
                let deleteAction = IPodLCDModalAction(title: "Delete", style: .destructive, iconKind: .trash) { [weak self] _ in
                    self?.handleNowPlayingArtworkDeleteRequest(for: track)
                }
                screenView.presentLCDActionTilesModal(
                    actions: [outputAction, deleteAction],
                    defaultFocusIndex: 0,
                    onCancel: { [weak self] in
                        self?.screenView.setNowPlayingArtworkPressed(false, animated: true)
                    }
                )
                return
            }
        }

        if !isNowPlayingActive, let top = menuStack.last {
            switch top.node {
            case .allSongs:
                if !screenView.isPlaylistsCardSelected {
                    let songs = IPodMusicLibrary.shared.allTracks
                    if let trackIdx = screenView.selectedCoverTrackIndex, songs.indices.contains(trackIdx) {
                        handleCoverFlowSongDeleteRequest(for: songs[trackIdx])
                    }
                    return
                }

            case .streamingSongs(let pageIndex):
                if !screenView.isCoverFlowOffline,
                   !screenView.isSearchItemSelected,
                   !screenView.isRefreshItemSelected {
                    let pageData = IPodStreamingLibrary.shared.tracksPage(pageIndex: pageIndex)
                    if let trackIdx = screenView.selectedCoverTrackIndex, pageData.tracks.indices.contains(trackIdx) {
                        handleCoverFlowStreamingDeleteRequest(for: pageData.tracks[trackIdx], pageIndex: pageIndex)
                    }
                    return
                }

            case .videos:
                if !screenView.isCoverFlowOffline,
                   !screenView.isSearchItemSelected,
                   !screenView.isRefreshItemSelected {
                    let tracks = IPodVideoLibrary.shared.displayTracks
                    if let trackIdx = screenView.selectedCoverTrackIndex, tracks.indices.contains(trackIdx) {
                        handleCoverFlowVideoDeleteRequest(for: tracks[trackIdx])
                    }
                    return
                }

            case .radio:
                if !screenView.isCoverFlowOffline,
                   !screenView.isSearchItemSelected,
                   !screenView.isRefreshItemSelected {
                    let tracks = IPodRadioLibrary.shared.displayTracks
                    if let trackIdx = screenView.selectedCoverTrackIndex, tracks.indices.contains(trackIdx) {
                        let stationTrack = tracks[trackIdx]
                        if activeRadioSearchQuery != nil && !IPodRadioLibrary.shared.isSaved(trackId: stationTrack.id) {
                            if let added = IPodRadioLibrary.shared.toggleSavedStation(forTrackId: stationTrack.id) {
                                IPodAppearancePreferences.shared.triggerHapticIfEnabled(style: .medium)
                                screenView.updateRadioSearchSelection(trackId: stationTrack.id, isSelected: added)
                                screenView.showStatusBanner(added ? "Added to Radio" : "Removed from Radio")
                            }
                        } else {
                            handleCoverFlowRadioDeleteRequest(for: stationTrack)
                        }
                    }
                    return
                }

            case .podcasts:
                if !screenView.isCoverFlowOffline,
                   !screenView.isSearchItemSelected,
                   !screenView.isRefreshItemSelected {
                    let tracks = IPodPodcastLibrary.shared.displayShowTracks
                    if let trackIdx = screenView.selectedCoverTrackIndex, tracks.indices.contains(trackIdx) {
                        let showTrack = tracks[trackIdx]
                        if (activePodcastSearchQuery != nil || IPodPodcastLibrary.shared.isShowingDiscovery) && !IPodPodcastLibrary.shared.isSaved(trackId: showTrack.id) {
                            if let added = IPodPodcastLibrary.shared.toggleSavedShow(forTrackId: showTrack.id) {
                                IPodAppearancePreferences.shared.triggerHapticIfEnabled(style: .medium)
                                screenView.updateRadioSearchSelection(trackId: showTrack.id, isSelected: added)
                                screenView.showStatusBanner(added ? "Added to Podcasts" : "Removed from Podcasts")
                            }
                        } else {
                            handleCoverFlowPodcastDeleteRequest(for: showTrack)
                        }
                    }
                    return
                }

            case .podcastEpisodes:
                return

            case .playlists:
                if !screenView.isNewPlaylistItemSelected,
                   let group = screenView.selectedPlaylistGroup {
                    handlePlaylistDeleteRequest(for: group)
                    return
                }

            case .playlistTracks(let group):
                pushMenu(.playlistSongPicker(playlistId: group.id))
                return

            case .playlistSongPicker:
                return

            case .root:
                IPodAppearancePreferences.shared.triggerHapticIfEnabled(style: .medium)
                pushMenu(.settings)
                return

            case .music, .settings:
                return
            }
        }
    }

    func clickWheelDidLongPressSelect() {
        screenView.dismissBootOverlayImmediatelyIfNeeded()
        guard !screenView.isModalPresented, !isWheelTimerMode else { return }
        pendingWheelSeekTarget = nil

        if isNowPlayingActive {
            enterWheelTimerMode()
            return
        }

        if let top = menuStack.last {
            switch top.node {
            case .playlists:
                if !screenView.isNewPlaylistItemSelected,
                   let group = screenView.selectedPlaylistGroup {
                    presentPlaylistCoverOptions(for: group)
                }
                return

            case .root:
                if hasActivePlaybackSession {
                    IPodAppearancePreferences.shared.triggerHapticIfEnabled(style: .medium)
                    openNowPlayingScreen(animateFromCoverFlow: false, animateFromMenu: true)
                }
                return

            case .allSongs, .streamingSongs, .videos, .radio, .podcasts, .podcastEpisodes, .playlistTracks, .playlistSongPicker, .music, .settings:
                return
            }
        }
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
            if currentQueue.indices.contains(currentTrackIndex),
               IPodVideoLibrary.isVideoTrackId(currentQueue[currentTrackIndex].id) {
                if isVideoAudioOnlyMode {
                    switchVideoToAudioOnlyMode(false)
                } else {
                    enterLandscapeVideoFullscreen()
                }
                return
            }
            if currentQueue.indices.contains(currentTrackIndex),
               (currentQueue[currentTrackIndex].id.hasPrefix("radio_") || IPodPodcastLibrary.isEpisodeTrackId(currentQueue[currentTrackIndex].id)) {
                if nowPlayingBarMode != .duration {
                    nowPlayingBarMode = .duration
                    updateIdleTimerForLyrics()
                    screenView.setNowPlayingBarMode(.duration)
                }
                return
            }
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
            let entries = rootMenuEntries()
            guard entries.indices.contains(idx) else { break }
            let selectedAction = entries[idx].action
            lastSelectedRootAction = selectedAction
            switch selectedAction {
            case .offlineMusic:
                pushMenu(.allSongs)
            case .streaming:
                pushMenu(.streamingSongs(pageIndex: 0))
            case .videos:
                pushMenu(.videos(pageIndex: 0))
            case .radio:
                pushMenu(.radio(pageIndex: 0))
            case .podcasts:
                pushMenu(.podcasts)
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

        case .videos:
            if screenView.isCoverFlowOffline {
                if let query = activeVideoSearchQuery, !query.isEmpty {
                    performVideoSearch(query: query)
                } else {
                    refreshVideosList()
                }
                return
            }
            if screenView.isSearchItemSelected {
                presentVideoSearchPopup()
                return
            }
            if screenView.isRefreshItemSelected {
                if let query = activeVideoSearchQuery, !query.isEmpty {
                    performVideoSearch(query: query)
                } else {
                    refreshVideosList()
                }
                return
            }
            let videoTracks = IPodVideoLibrary.shared.displayTracks
            if let trackIdx = screenView.selectedCoverTrackIndex, videoTracks.indices.contains(trackIdx) {
                let chosen = videoTracks[trackIdx]
                startQueue(
                    tracks: videoTracks,
                    at: 0,
                    selectedTrack: chosen,
                    useRelatedOrder: true
                )
            }

        case .radio:
            if screenView.isCoverFlowOffline {
                if let query = activeRadioSearchQuery, !query.isEmpty {
                    performRadioSearch(query: query)
                } else {
                    loadRadioCatalog()
                }
                return
            }
            if screenView.isSearchItemSelected {
                presentRadioSearchPopup()
                return
            }
            if screenView.isRefreshItemSelected {
                if let query = activeRadioSearchQuery, !query.isEmpty {
                    performRadioSearch(query: query)
                } else {
                    loadRadioCatalog()
                }
                return
            }
            let radioTracks = IPodRadioLibrary.shared.displayTracks
            if let trackIdx = screenView.selectedCoverTrackIndex, radioTracks.indices.contains(trackIdx) {
                startQueue(
                    tracks: radioTracks,
                    at: trackIdx,
                    useRelatedOrder: false
                )
            }

        case .podcasts:
            if screenView.isCoverFlowOffline {
                if let query = activePodcastSearchQuery, !query.isEmpty {
                    performPodcastSearch(query: query)
                } else {
                    loadPodcastsCatalog()
                }
                return
            }
            if screenView.isSearchItemSelected {
                let isSearching = (activePodcastSearchQuery != nil)
                let isDiscovering = !isSearching && IPodPodcastLibrary.shared.isShowingDiscovery
                if !isSearching && !isDiscovering {
                    loadPodcastsCatalog(discoverRandom: true)
                } else {
                    presentPodcastSearchPopup()
                }
                return
            }
            if screenView.isRefreshItemSelected {
                if let query = activePodcastSearchQuery, !query.isEmpty {
                    performPodcastSearch(query: query)
                } else {
                    loadPodcastsCatalog(discoverRandom: true)
                }
                return
            }
            let showTracks = IPodPodcastLibrary.shared.displayShowTracks
            if let trackIdx = screenView.selectedCoverTrackIndex, showTracks.indices.contains(trackIdx),
               let show = IPodPodcastLibrary.shared.show(forTrackId: showTracks[trackIdx].id) {
                pushMenu(.podcastEpisodes(show))
            }

        case .podcastEpisodes(let show):
            if screenView.isCoverFlowOffline {
                loadPodcastEpisodes(for: show, forceRefresh: true)
                return
            }
            let episodes = IPodPodcastLibrary.shared.cachedEpisodeTracks(for: show)
            if let trackIdx = screenView.selectedCoverTrackIndex, episodes.indices.contains(trackIdx) {
                startQueue(tracks: episodes, at: trackIdx, useRelatedOrder: false)
            }

        case .playlists:
            if screenView.isNewPlaylistItemSelected {
                presentCreatePlaylistDialog()
            } else if let group = screenView.selectedPlaylistGroup {
                pushMenu(.playlistTracks(group))
            }

        case .playlistTracks(let group):
            let latestTracks = IPodMusicLibrary.shared.playlist(withId: group.id)?.tracks ?? group.tracks
            if let trackIdx = screenView.selectedCoverTrackIndex, latestTracks.indices.contains(trackIdx) {
                let selected = latestTracks[trackIdx]
                var remaining = latestTracks
                remaining.remove(at: trackIdx)
                let shuffledQueue = [selected] + remaining.shuffled()
                startQueue(tracks: shuffledQueue, at: 0, useRelatedOrder: false, sourcePlaylistId: group.id)
            }

        case .playlistSongPicker(let playlistId):
            let allSongs = IPodMusicLibrary.shared.allTracks
            if let trackIdx = screenView.selectedCoverTrackIndex, allSongs.indices.contains(trackIdx) {
                let track = allSongs[trackIdx]
                let nextSelected = !IPodMusicLibrary.shared.isTrack(track.id, inPlaylistId: playlistId)
                screenView.updateCoverTrackSelection(trackId: track.id, isSelected: nextSelected)
                _ = IPodMusicLibrary.shared.toggleTrack(track, inPlaylistId: playlistId)
            }

        case .allSongs:
            if screenView.isPlaylistsCardSelected {
                pushMenu(.playlists)
                return
            }
            let songs = IPodMusicLibrary.shared.allTracks
            if let trackIdx = screenView.selectedCoverTrackIndex, songs.indices.contains(trackIdx) {
                let selected = songs[trackIdx]
                var remaining = songs
                remaining.remove(at: trackIdx)
                let shuffledQueue = [selected] + remaining.shuffled()
                startQueue(tracks: shuffledQueue, at: 0, useRelatedOrder: false)
            }

        case .settings:
            if idx == 0 {
                let allThemes = IPodColorTheme.allCases
                if let currentIdx = allThemes.firstIndex(of: screenView.theme) {
                    let nextTheme = allThemes[(currentIdx + 1) % allThemes.count]
                    UIView.transition(
                        with: self.view,
                        duration: 0.24,
                        options: [.transitionCrossDissolve, .beginFromCurrentState, .allowUserInteraction]
                    ) {
                        self.screenView.theme = nextTheme
                        if self.playingTrackArtwork == nil {
                            self.updateAmbientGlow(from: nil)
                        }
                        self.applyThemeToBodyAndWheel()
                        self.renderTopMenu(restoreIndex: 0)
                        self.view.layoutIfNeeded()
                    }
                    syncAppearanceToLockPod()
                }
            } else if idx == 1 {
                presentTintColorPickerModal()
            } else if idx == 2 {
                isAmbientGlowEnabled.toggle()
                syncAppearanceToLockPod()
                UIView.animate(withDuration: 0.30) {
                    self.applyGlowColors(self.currentGlowColor)
                }
                updateSettingsSwitchRow(at: 2, title: "Ambient Glow", isOn: isAmbientGlowEnabled)
            } else if idx == 3 {
                IPodAppearancePreferences.shared.isClickSoundEnabled.toggle()
                syncAppearanceToLockPod()
                updateSettingsSwitchRow(at: 3, title: "Click Sound", isOn: IPodAppearancePreferences.shared.isClickSoundEnabled)
            } else if idx == 4 {
                let nextHaptics = !IPodAppearancePreferences.shared.isHapticsEnabled
                IPodAppearancePreferences.shared.isHapticsEnabled = nextHaptics
                if nextHaptics {
                    IPodAppearancePreferences.shared.triggerHapticIfEnabled(style: .medium)
                }
                syncAppearanceToLockPod()
                updateSettingsSwitchRow(at: 4, title: "Haptics", isOn: nextHaptics)
            } else if idx == 5 {
                toggleHomeScreenAppIcon()
            }
        }
    }

    private func updateSettingsSwitchRow(at index: Int, title: String, isOn: Bool) {
        guard !isNowPlayingActive, let top = menuStack.last, case .settings = top.node else {
            return
        }
        let updated = IPodMenuRow(
            title: title,
            hasSubmenu: false,
            valueBadge: isOn ? "ON" : "OFF",
            isPositiveToggle: isOn
        )
        screenView.updateMenuRow(updated, at: index, animated: true)
    }

    private func applyTintChangeRefresh(syncLockPod: Bool) {
        screenView.refreshAppearance()
        if playingTrackArtwork == nil {
            updateAmbientGlow(from: nil)
        }
        if !isNowPlayingActive, let top = menuStack.last, case .settings = top.node {
            renderTopMenu(restoreIndex: 1)
        }
        if syncLockPod {
            syncAppearanceToLockPod()
        }
    }

    private func presentTintColorPickerModal() {
        screenView.presentTintPickerModal(
            onSelectPreset: { [weak self] presetId in
                IPodAppearancePreferences.shared.setPreset(id: presetId)
                self?.applyTintChangeRefresh(syncLockPod: true)
            },
            onPreviewCustom: { [weak self] h, s, b in
                IPodAppearancePreferences.shared.setCustomHSB(hue: h, saturation: s, brightness: b)
                self?.applyTintChangeRefresh(syncLockPod: false)
            },
            onCommitCustom: { [weak self] h, s, b in
                IPodAppearancePreferences.shared.setCustomHSB(hue: h, saturation: s, brightness: b)
                self?.applyTintChangeRefresh(syncLockPod: true)
            },
            onRestorePreview: { [weak self] savedId, savedH, savedS, savedB in
                if savedId == "custom" {
                    IPodAppearancePreferences.shared.setCustomHSB(hue: savedH, saturation: savedS, brightness: savedB)
                } else {
                    IPodAppearancePreferences.shared.setPreset(id: savedId)
                }
                self?.applyTintChangeRefresh(syncLockPod: false)
            }
        )
    }

    func clickWheelDidLongPressPlayPause() {
        screenView.dismissBootOverlayImmediatelyIfNeeded()
        pendingLockScreenAudioOnlyWorkItem?.cancel()
        pendingLockScreenAudioOnlyWorkItem = nil

        if currentQueue.indices.contains(currentTrackIndex),
           IPodVideoLibrary.isVideoTrackId(currentQueue[currentTrackIndex].id) {
            syncLandscapeVideoModeToLockPod(isLandscapeVideoFullscreen)
            if !isVideoAudioOnlyMode {
                beginShortScreenLockBackgroundTask()
                player?.preventsDisplaySleepDuringVideoPlayback = false
                UIApplication.shared.isIdleTimerDisabled = false
                screenView.freezePortraitVideoFrameForLockTransition()
                let work = DispatchWorkItem { [weak self] in
                    guard let self = self else { return }
                    self.pendingLockScreenAudioOnlyWorkItem = nil
                    if !self.didAutoEnterAudioOnlyForScreenLock && !self.isVideoAudioOnlyMode {
                        self.enterAudioOnlyForScreenLock(updateVisualUIImmediately: true)
                    } else {
                        self.finalizeAudioOnlyVisualBehindCurtainIfNeeded()
                    }
                }
                pendingLockScreenAudioOnlyWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.25, execute: work)
            }
        } else {
            syncLandscapeVideoModeToLockPod(false)
        }
        syncAppearanceToLockPod()
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName("com.local.ipod.lockScreenRequest" as CFString),
            nil,
            nil,
            true
        )
    }

    func clickWheelDidReleasePlayPauseAfterLockHold() {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName("com.local.ipod.lockScreenPlayPauseReleased" as CFString),
            nil,
            nil,
            true
        )
    }

    func clickWheelDidContinueHoldPlayPauseToScreenOff() {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName("com.local.ipod.lockScreenTurnOff" as CFString),
            nil,
            nil,
            true
        )
    }

    func clickWheelDidPressPlayPause() {
        screenView.dismissBootOverlayImmediatelyIfNeeded()
        if screenView.isModalPresented || isWheelTimerMode {
            return
        }
        if isPlaying || isNowPlayingActive {
            togglePlayPause()
            return
        }

        if let top = menuStack.last {
            switch top.node {
            case .allSongs:
                triggerShuffleLocalSongs(tracks: IPodMusicLibrary.shared.allTracks)
                return
            case .playlistTracks(let group):
                let latestTracks = IPodMusicLibrary.shared.playlist(withId: group.id)?.tracks ?? group.tracks
                if !latestTracks.isEmpty {
                    triggerShuffleLocalSongs(tracks: latestTracks, sourcePlaylistId: group.id)
                    return
                }
            case .streamingSongs:
                triggerShuffleStreamingSongs()
                return
            default:
                break
            }
        }

        if player != nil {
            togglePlayPause()
            return
        }

        let allSongs = IPodMusicLibrary.shared.allTracks
        if !allSongs.isEmpty {
            pendingShuffleAllSongsOnLibraryLoad = false
            triggerShuffleLocalSongs(tracks: allSongs)
        } else if !isMusicLibraryLoaded {
            pendingShuffleAllSongsOnLibraryLoad = true
        } else {
            screenView.showStatusBanner("No Songs")
        }
    }

    func clickWheelDidPressNext() {
        if screenView.isModalPresented {
            screenView.stepModalHorizontally(by: 1)
            return
        }
        playNextTrack()
    }

    func clickWheelDidPressPrevious() {
        if screenView.isModalPresented {
            screenView.stepModalHorizontally(by: -1)
            return
        }
        playPreviousTrack()
    }

    // MARK: - Native AVPlayer Audio Engine + Stream Watchdog Tweak
    private func startQueue(
        tracks: [IPodTrack],
        at index: Int,
        selectedTrack: IPodTrack? = nil,
        useRelatedOrder: Bool = false,
        sourcePlaylistId: String? = nil
    ) {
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
            activeQueuePlaylistId = sourcePlaylistId
            if !isPlaying {
                if targetTrack.id.hasPrefix("radio_") {
                    resumeCurrentRadioLive()
                } else {
                    player?.play()
                    isPlaying = true
                    screenView.updatePlayState(isPlaying: true)
                    videoFullscreenOverlay.updatePlayState(isPlaying: true)
                }
            }
            openNowPlayingScreen(animateFromCoverFlow: wasCoverFlow)
            return
        }

        activeQueuePlaylistId = sourcePlaylistId
        if useRelatedOrder {
            isShuffleActive = true
            currentQueue = [targetTrack]
            currentTrackIndex = 0
        } else {
            isShuffleActive = false
            currentQueue = tracks
            currentTrackIndex = tracks.firstIndex(where: { $0.id == targetTrack.id }) ?? max(0, min(index, tracks.count - 1))
        }

        watchdogRecoveriesForCurrentTrack = 0
        shouldRecordCurrentVideoAsFavorite = true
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
        let isVideo = IPodVideoLibrary.isVideoTrackId(track.id)
        screenView.updateVideoPresentationState(
            isVideo: isVideo,
            audioOnly: isVideo ? isVideoAudioOnlyMode : false,
            qualityLabel: activeVideoQuality?.label
        )
        if isVideo && !isVideoAudioOnlyMode && !isLandscapeVideoFullscreen {
            attachVideoPlayer(player, toLandscape: false)
        } else if !isVideo || isVideoAudioOnlyMode {
            attachVideoPlayer(nil, toLandscape: false)
        } else {
            screenView.portraitVideoLayer.player = nil
        }
        screenView.showNowPlaying(
            track: track,
            index: currentTrackIndex,
            total: currentQueue.count,
            transitionDirection: transitionDirection,
            animateFromCoverFlow: animateFromCoverFlow,
            animateFromMenu: animateFromMenu
        )
        syncDownloadButtonState(for: track)
        if track.id.hasPrefix("radio_") {
            let curRaw = player?.currentItem != nil ? CMTimeGetSeconds(player?.currentTime() ?? .zero) : 0
            let displayElapsed = currentDisplayElapsed(for: track, rawPlayerElapsed: curRaw)
            screenView.updateProgress(elapsed: displayElapsed, duration: track.duration)
        }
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
                screenView.showStatusBanner("Download cancelled")
            }
        case .downloaded:
            break
        }
    }

    private func handleNowPlayingArtworkDeleteRequest(for track: IPodTrack) {
        if track.id.hasPrefix("innertube_") {
            if IPodStreamingLibrary.shared.downloadState(for: track) == .downloaded {
                screenView.presentLCDConfirmModal(
                    title: "Delete Song?",
                    message: "Remove \"\(track.title)\" from Downloads?",
                    confirmTitle: "Delete",
                    isDestructive: true,
                    cancelTitle: "Cancel",
                    showButtons: false,
                    hintText: nil,
                    onCancel: { [weak self] in
                        self?.screenView.setNowPlayingArtworkPressed(false, animated: true)
                    },
                    onConfirm: { [weak self] in
                        self?.screenView.shatterNowPlayingArtwork(keepHiddenForTrackChange: false) {
                            if IPodStreamingLibrary.shared.deleteDownloadedTrack(for: track) {
                                self?.screenView.showStatusBanner("Removed from Downloads")
                            }
                        }
                    }
                )
            } else {
                screenView.presentLCDConfirmModal(
                    title: "Delete Song?",
                    message: "Remove \"\(track.title)\" from Streaming?",
                    confirmTitle: "Delete",
                    isDestructive: true,
                    cancelTitle: "Cancel",
                    showButtons: false,
                    hintText: nil,
                    onCancel: { [weak self] in
                        self?.screenView.setNowPlayingArtworkPressed(false, animated: true)
                    },
                    onConfirm: { [weak self] in
                        self?.screenView.shatterNowPlayingArtwork(keepHiddenForTrackChange: true) {
                            guard let self = self else { return }
                            _ = IPodStreamingLibrary.shared.removeStreamingTrack(track)
                            self.removeTracksFromQueue { $0.id == track.id }
                            self.screenView.showStatusBanner("Removed from Streaming")
                        }
                    }
                )
            }
            return
        }

        guard let fileURL = track.assetURL, fileURL.isFileURL else {
            screenView.setNowPlayingArtworkPressed(false, animated: true)
            screenView.showStatusBanner("Apple Music tracks cannot be deleted")
            return
        }

        screenView.presentLCDConfirmModal(
            title: "Delete Song?",
            message: "Remove \"\(track.title)\" from Library?",
            confirmTitle: "Delete",
            isDestructive: true,
            cancelTitle: "Cancel",
            showButtons: false,
            hintText: nil,
            onCancel: { [weak self] in
                self?.screenView.setNowPlayingArtworkPressed(false, animated: true)
            },
            onConfirm: { [weak self] in
                self?.screenView.shatterNowPlayingArtwork(keepHiddenForTrackChange: true) {
                    self?.deleteLocalMusicTrack(expectedTrackId: track.id, fileURL: fileURL)
                }
            }
        )
    }

    private func handleCoverFlowStreamingDeleteRequest(for track: IPodTrack, pageIndex: Int) {
        IPodAppearancePreferences.shared.triggerHapticIfEnabled(style: .medium)
        screenView.setCenteredCoverFlowArtworkPressed(true, animated: true)

        screenView.presentLCDConfirmModal(
            title: "Delete Song?",
            message: "Remove \"\(track.title)\" from Streaming?",
            confirmTitle: "Delete",
            isDestructive: true,
            cancelTitle: "Cancel",
            showButtons: false,
            hintText: nil,
            onCancel: { [weak self] in
                self?.screenView.setCenteredCoverFlowArtworkPressed(false, animated: true)
            },
            onConfirm: { [weak self] in
                self?.screenView.shatterCenteredCoverFlowArtwork {
                    guard let self = self else { return }
                    _ = IPodStreamingLibrary.shared.removeStreamingTrack(track)
                    self.removeTracksFromQueue { $0.id == track.id }
                    let updatedPage = IPodStreamingLibrary.shared.tracksPage(pageIndex: pageIndex)
                    self.screenView.removeCenteredCoverFlowStreamingAfterDelete(updatedTracks: updatedPage.tracks)
                    if !self.menuStack.isEmpty {
                        self.menuStack[self.menuStack.count - 1].selectedIndex = self.screenView.selectedIndex
                    }
                    self.screenView.showStatusBanner("Removed from Streaming")
                }
            }
        )
    }

    private func handleCoverFlowPodcastDeleteRequest(for showTrack: IPodTrack) {
        IPodAppearancePreferences.shared.triggerHapticIfEnabled(style: .medium)
        screenView.setCenteredCoverFlowArtworkPressed(true, animated: true)

        screenView.presentLCDConfirmModal(
            title: "Delete Podcast?",
            message: "Remove \"\(showTrack.title)\" from Podcasts?",
            confirmTitle: "Delete",
            isDestructive: true,
            cancelTitle: "Cancel",
            showButtons: false,
            hintText: nil,
            onCancel: { [weak self] in
                self?.screenView.setCenteredCoverFlowArtworkPressed(false, animated: true)
            },
            onConfirm: { [weak self] in
                guard let self = self else { return }
                let completeDelete = { [weak self] in
                    guard let self = self else { return }
                    if let added = IPodPodcastLibrary.shared.toggleSavedShow(forTrackId: showTrack.id) {
                        if self.activePodcastSearchQuery != nil {
                            self.screenView.setCenteredCoverFlowArtworkPressed(false, animated: true)
                            self.screenView.updateRadioSearchSelection(trackId: showTrack.id, isSelected: added)
                        } else if !added {
                            self.screenView.removeCenteredCoverFlowRadioStation(updatedTracks: IPodPodcastLibrary.shared.displayShowTracks)
                            if !self.menuStack.isEmpty {
                                self.menuStack[self.menuStack.count - 1].selectedIndex = self.screenView.selectedIndex
                            }
                        }
                        self.screenView.showStatusBanner(added ? "Added to Podcasts" : "Removed from Podcasts")
                    }
                }
                if self.activePodcastSearchQuery != nil {
                    completeDelete()
                } else {
                    self.screenView.shatterCenteredCoverFlowArtwork {
                        completeDelete()
                    }
                }
            }
        )
    }

    private func handleCoverFlowRadioDeleteRequest(for stationTrack: IPodTrack) {
        IPodAppearancePreferences.shared.triggerHapticIfEnabled(style: .medium)
        screenView.setCenteredCoverFlowArtworkPressed(true, animated: true)

        screenView.presentLCDConfirmModal(
            title: "Delete Radio?",
            message: "Remove \"\(stationTrack.title)\" from Radio?",
            confirmTitle: "Delete",
            isDestructive: true,
            cancelTitle: "Cancel",
            showButtons: false,
            hintText: nil,
            onCancel: { [weak self] in
                self?.screenView.setCenteredCoverFlowArtworkPressed(false, animated: true)
            },
            onConfirm: { [weak self] in
                guard let self = self else { return }
                let completeRadioDelete = { [weak self] in
                    guard let self = self else { return }
                    if let added = IPodRadioLibrary.shared.toggleSavedStation(forTrackId: stationTrack.id) {
                        if self.activeRadioSearchQuery != nil {
                            self.screenView.setCenteredCoverFlowArtworkPressed(false, animated: true)
                            self.screenView.updateRadioSearchSelection(trackId: stationTrack.id, isSelected: added)
                        } else if !added {
                            self.screenView.removeCenteredCoverFlowRadioStation(updatedTracks: IPodRadioLibrary.shared.displayTracks)
                            if !self.menuStack.isEmpty {
                                self.menuStack[self.menuStack.count - 1].selectedIndex = self.screenView.selectedIndex
                            }
                        }
                        if !added {
                            self.removeTracksFromQueue { $0.id == stationTrack.id }
                        }
                        self.screenView.showStatusBanner(added ? "Added to Radio" : "Removed from Radio")
                    }
                }
                if self.activeRadioSearchQuery != nil {
                    completeRadioDelete()
                } else {
                    self.screenView.shatterCenteredCoverFlowArtwork {
                        completeRadioDelete()
                    }
                }
            }
        )
    }

    private func handleNowPlayingRadioDeleteRequest(for stationTrack: IPodTrack) {
        IPodAppearancePreferences.shared.triggerHapticIfEnabled(style: .medium)
        screenView.setNowPlayingArtworkPressed(true, animated: true)

        screenView.presentLCDConfirmModal(
            title: "Delete Radio?",
            message: "Remove \"\(stationTrack.title)\" from Radio?",
            confirmTitle: "Delete",
            isDestructive: true,
            cancelTitle: "Cancel",
            showButtons: false,
            hintText: nil,
            onCancel: { [weak self] in
                self?.screenView.setNowPlayingArtworkPressed(false, animated: true)
            },
            onConfirm: { [weak self] in
                self?.screenView.shatterNowPlayingArtwork(keepHiddenForTrackChange: true) {
                    guard let self = self else { return }
                    if let added = IPodRadioLibrary.shared.toggleSavedStation(forTrackId: stationTrack.id), !added {
                        self.removeTracksFromQueue { $0.id == stationTrack.id }
                        self.screenView.showStatusBanner("Removed from Radio")
                    }
                }
            }
        )
    }

    private func handleNowPlayingStreamingHoldMenu(for track: IPodTrack) {
        IPodAppearancePreferences.shared.triggerHapticIfEnabled(style: .medium)
        screenView.setNowPlayingArtworkPressed(true, animated: true)

        let dlState = IPodStreamingLibrary.shared.downloadState(for: track)
        let primaryAction: IPodLCDModalAction

        switch dlState {
        case .notDownloaded:
            primaryAction = IPodLCDModalAction(title: "Download", style: .primary, iconKind: .download) { [weak self] _ in
                guard let self = self else { return }
                self.screenView.setNowPlayingArtworkPressed(false, animated: true)
                self.handleNowPlayingDownloadAction()
                self.screenView.showStatusBanner("Downloading...")
            }

        case .downloading:
            primaryAction = IPodLCDModalAction(title: "Cancel", style: .primary, iconKind: .cancelDownload) { [weak self] _ in
                guard let self = self else { return }
                self.screenView.setNowPlayingArtworkPressed(false, animated: true)
                self.handleNowPlayingDownloadAction()
            }

        case .downloaded:
            primaryAction = IPodLCDModalAction(title: "Delete File", style: .primary, iconKind: .trash) { [weak self] _ in
                guard let self = self else { return }
                self.handleNowPlayingArtworkDeleteRequest(for: track)
            }
        }

        var modalActions = [primaryAction]
        if currentHeadsetConnected() {
            modalActions.append(makeAudioOutputModalAction())
        }
        screenView.presentLCDActionTilesModal(
            actions: modalActions,
            defaultFocusIndex: 0,
            onCancel: { [weak self] in
                self?.screenView.setNowPlayingArtworkPressed(false, animated: true)
            }
        )
    }

    private func handleCoverFlowVideoDeleteRequest(for videoTrack: IPodTrack) {
        IPodAppearancePreferences.shared.triggerHapticIfEnabled(style: .medium)
        screenView.setCenteredCoverFlowArtworkPressed(true, animated: true)

        screenView.presentLCDConfirmModal(
            title: "Delete Video?",
            message: "Remove \"\(videoTrack.title)\" from Videos?",
            confirmTitle: "Delete",
            isDestructive: true,
            cancelTitle: "Cancel",
            showButtons: false,
            hintText: nil,
            onCancel: { [weak self] in
                self?.screenView.setCenteredCoverFlowArtworkPressed(false, animated: true)
            },
            onConfirm: { [weak self] in
                self?.screenView.shatterCenteredCoverFlowArtwork {
                    guard let self = self else { return }
                    if self.currentVideoSessionTrack?.id == videoTrack.id {
                        self.clearTrackedVideoSession()
                    }
                    _ = IPodVideoLibrary.shared.removeVideoTrack(videoTrack)
                    self.removeTracksFromQueue { $0.id == videoTrack.id }
                    self.screenView.removeCenteredCoverFlowStreamingAfterDelete(updatedTracks: IPodVideoLibrary.shared.displayTracks)
                    if !self.menuStack.isEmpty {
                        self.menuStack[self.menuStack.count - 1].selectedIndex = self.screenView.selectedIndex
                    }
                    self.screenView.showStatusBanner("Removed from Videos")
                }
            }
        )
    }

    private func handleNowPlayingSwitchToAudioOnlyRequest() {
        IPodAppearancePreferences.shared.triggerHapticIfEnabled(style: .medium)

        screenView.presentLCDConfirmModal(
            title: "Audio Only Mode?",
            message: "Play audio only to save data & let screen turn off?",
            confirmTitle: "Audio Only",
            isDestructive: false,
            cancelTitle: "Cancel",
            showButtons: false,
            hintText: nil,
            onCancel: nil,
            onConfirm: { [weak self] in
                self?.switchVideoToAudioOnlyMode(true)
            }
        )
    }

    private func handleNowPlayingVideoAudioOnlyHoldMenu(for videoTrack: IPodTrack) {
        IPodAppearancePreferences.shared.triggerHapticIfEnabled(style: .medium)

        screenView.presentLCDConfirmModal(
            title: "Video Mode?",
            message: "Switch back to video playback?",
            confirmTitle: "Back to Video",
            isDestructive: false,
            cancelTitle: "Cancel",
            showButtons: false,
            hintText: nil,
            onCancel: nil,
            onConfirm: { [weak self] in
                self?.switchVideoToAudioOnlyMode(false)
            }
        )
    }

    private func handleCoverFlowSongDeleteRequest(for track: IPodTrack) {
        guard let fileURL = track.assetURL, fileURL.isFileURL else {
            screenView.showStatusBanner("Apple Music tracks cannot be deleted")
            return
        }

        IPodAppearancePreferences.shared.triggerHapticIfEnabled(style: .medium)
        screenView.setCenteredCoverFlowArtworkPressed(true, animated: true)

        screenView.presentLCDConfirmModal(
            title: "Delete Song?",
            message: "Remove \"\(track.title)\" from Library?",
            confirmTitle: "Delete",
            isDestructive: true,
            cancelTitle: "Cancel",
            showButtons: false,
            hintText: nil,
            onCancel: { [weak self] in
                self?.screenView.setCenteredCoverFlowArtworkPressed(false, animated: true)
            },
            onConfirm: { [weak self] in
                self?.screenView.shatterCenteredCoverFlowArtwork {
                    guard let self = self else { return }
                    if self.deleteLocalMusicTrack(expectedTrackId: track.id, fileURL: fileURL, skipMenuReload: true) {
                        self.screenView.removeCenteredCoverFlowSongsAfterDelete(updatedTracks: IPodMusicLibrary.shared.allTracks)
                        if !self.menuStack.isEmpty {
                            self.menuStack[self.menuStack.count - 1].selectedIndex = self.screenView.selectedIndex
                        }
                    }
                }
            }
        )
    }

    private func handlePlaylistDeleteRequest(for group: IPodPlaylistGroup) {
        IPodAppearancePreferences.shared.triggerHapticIfEnabled(style: .medium)
        screenView.setCenteredCoverFlowArtworkPressed(true, animated: true)

        screenView.presentLCDConfirmModal(
            title: "Delete Playlist?",
            message: "Remove \"\(group.name)\"?",
            confirmTitle: "Delete",
            isDestructive: true,
            cancelTitle: "Cancel",
            showButtons: false,
            hintText: nil,
            onCancel: { [weak self] in
                self?.screenView.setCenteredCoverFlowArtworkPressed(false, animated: true)
            },
            onConfirm: { [weak self] in
                self?.screenView.shatterCenteredCoverFlowArtwork {
                    guard let self = self else { return }
                    self.isPerformingCoverFlowDeleteAnimation = true
                    let deleted = IPodMusicLibrary.shared.deletePlaylist(id: group.id)
                    self.isPerformingCoverFlowDeleteAnimation = false
                    if deleted {
                        if self.activeQueuePlaylistId == group.id {
                            self.stopPlaybackAndClearActiveQueue()
                        }
                        self.screenView.removeCenteredCoverFlowPlaylistsAfterDelete(updatedPlaylists: IPodMusicLibrary.shared.playlists)
                        if !self.menuStack.isEmpty, case .playlists = self.menuStack[self.menuStack.count - 1].node {
                            self.menuStack[self.menuStack.count - 1].selectedIndex = self.screenView.selectedIndex
                        }
                        self.screenView.showStatusBanner("Playlist deleted")
                    }
                }
            }
        )
    }

    @discardableResult
    private func deleteLocalMusicTrack(expectedTrackId: String, fileURL: URL, skipMenuReload: Bool = false) -> Bool {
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
            screenView.showStatusBanner("Failed to delete song")
            return false
        }

        IPodStreamingLibrary.shared.unregisterDownloadedFile(at: fileURL)
        IPodMusicLibrary.shared.reloadAllSources()

        refreshPlaylistNodesInMenuStack()
        removeTracksFromQueue { $0.id == expectedTrackId }

        if !isNowPlayingActive && !skipMenuReload {
            let preservedIdx = max(0, screenView.selectedIndex)
            renderTopMenu(restoreIndex: preservedIdx)
        }

        screenView.showStatusBanner("Removed from Library")
        return true
    }

    private func handleMusicLibraryUpdated() {
        refreshPlaylistNodesInMenuStack()

        let availableLocalIds = Set(IPodMusicLibrary.shared.allTracks.map { $0.id })
        removeTracksFromQueue {
            !$0.id.hasPrefix("innertube_")
                && !$0.id.hasPrefix("radio_")
                && !availableLocalIds.contains($0.id)
        }

        if !isNowPlayingActive && !isPerformingCoverFlowDeleteAnimation, let top = menuStack.last {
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
                if let refreshed = IPodMusicLibrary.shared.playlist(withId: group.id) {
                    menuStack[i].node = .playlistTracks(refreshed)
                } else {
                    let emptyGroup = IPodPlaylistGroup(
                        id: group.id,
                        name: group.name,
                        tracks: [],
                        nativePlaylist: group.nativePlaylist,
                        coverImage: group.coverImage
                    )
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
            let wasShowingNowPlaying = isNowPlayingActive
            stopPlaybackAndClearActiveQueue()
            if wasShowingNowPlaying {
                renderTopMenu(restoreIndex: 0, animateFromNowPlaying: true)
            } else if let top = menuStack.last, case .root = top.node {
                let entries = rootMenuEntries()
                let clampedIdx = min(max(0, screenView.selectedIndex), max(0, entries.count - 1))
                renderTopMenu(restoreIndex: clampedIdx)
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

    private func stopPlaybackAndClearActiveQueue() {
        trackChangeSequenceToken &+= 1
        pendingLockScreenAudioOnlyWorkItem?.cancel()
        pendingLockScreenAudioOnlyWorkItem = nil
        didAutoEnterAudioOnlyForScreenLock = false
        clearItemObservers()
        playbackTimer?.invalidate()
        playbackTimer = nil
        screenView.portraitVideoLayer.player = nil
        if isLandscapeVideoFullscreen {
            exitLandscapeVideoFullscreen()
        }
        currentVideoStream = nil
        activeVideoQuality = nil
        currentPlayerURL = nil
        isVideoAudioOnlyMode = false
        screenView.setVideoBuffering(false)
        screenView.updateVideoPresentationState(isVideo: false, audioOnly: false)
        player?.pause()
        player = nil
        isPlaying = false
        isShuffleActive = false
        currentQueue.removeAll()
        currentTrackIndex = 0
        activeQueuePlaylistId = nil
        radioAccumulatedSeconds = 0
        playingTrackArtwork = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        screenView.updatePlayState(isPlaying: false)
        updateAmbientGlow(from: nil)
        updateIdleTimerForLyrics()
    }

    private func clearItemObservers() {
        itemStatusObserver?.invalidate()
        itemStatusObserver = nil
        itemPresentationSizeObserver?.invalidate()
        itemPresentationSizeObserver = nil
        playerTimeControlObserver?.invalidate()
        playerTimeControlObserver = nil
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
        } else if IPodVideoLibrary.isVideoTrackId(track.id),
                  let cachedArt = IPodVideoLibrary.shared.cachedArtwork(for: IPodVideoLibrary.videoId(fromTrackId: track.id)) {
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

        if !isWatchdogRetry {
            saveCurrentPodcastProgressIfNeeded()
        }
        clearItemObservers()
        player?.pause()
        player = nil
        currentPlayerURL = nil
        screenView.portraitVideoLayer.player = nil
        videoFullscreenOverlay.playerLayer.player = nil
        resetWatchdogState()
        pendingWheelSeekTarget = nil
        committingWheelSeekTarget = nil
        committingWheelSeekDeadline = 0
        if !isWatchdogRetry {
            radioAccumulatedSeconds = 0
            watchdogRecoveriesForCurrentTrack = 0
            currentStreamFallbacks = []
            didTryAndroidFallbackForCurrentTrack = false
            if !IPodVideoLibrary.isVideoTrackId(track.id) {
                isVideoAudioOnlyMode = false
                if isLandscapeVideoFullscreen {
                    exitLandscapeVideoFullscreen()
                }
            }
            currentVideoStream = nil
            activeVideoQuality = nil
            isLiveStreamBehindEdge = false
            liveSeekHoldUntil = 0
            liveEdgeLatency = 10.0
            committingLandscapeSeekTarget = nil
            committingLandscapeSeekDeadline = 0
            screenView.updatePortraitVideoAspectRatio(16.0 / 9.0)
        }

        let isVideoTrack = IPodVideoLibrary.isVideoTrackId(track.id)
        if UIApplication.shared.applicationState != .active || isVideoTrack || track.id.hasPrefix("innertube_") || track.id.hasPrefix("radio_") {
            beginAudioTransitionBackgroundTask()
        }
        isPlaying = true
        playingTrackArtwork = track.artworkImage
        screenView.updatePlayState(isPlaying: true)
        videoFullscreenOverlay.updatePlayState(isPlaying: true)
        updateAmbientGlow(from: track.artworkImage)
        updateIdleTimerForLyrics()

        if isVideoTrack {
            screenView.updateVideoPresentationState(
                isVideo: true,
                audioOnly: isVideoAudioOnlyMode,
                qualityLabel: activeVideoQuality?.label ?? "360p"
            )
            screenView.setVideoBuffering(!isVideoAudioOnlyMode)
            videoFullscreenOverlay.setBuffering(!isVideoAudioOnlyMode && isLandscapeVideoFullscreen)
            if isLandscapeVideoFullscreen {
                videoFullscreenOverlay.updateMetadata(title: track.title, channel: track.artist)
                if track.duration <= 0 {
                    videoFullscreenOverlay.updateLiveProgress(fraction: 1.0, isAtLiveEdge: true, behindLiveSeconds: 0)
                }
            }
        } else {
            screenView.setVideoBuffering(false)
            videoFullscreenOverlay.setBuffering(false)
            screenView.updateVideoPresentationState(isVideo: false, audioOnly: false)
        }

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
            if track.id.hasPrefix("radio_") || isVideoTrack || IPodPodcastLibrary.isEpisodeTrackId(track.id) {
                screenView.applyLyrics(nil, for: track.id, currentElapsed: 0)
            } else {
                prefetchLyricsIfNeeded(for: track)
            }
            if track.id.hasPrefix("innertube_") {
                finalizeVideoSessionEngagement(didReachEnd: false, allowQuickSkip: true)
                IPodStreamingLibrary.shared.recordStreamingListen(track: track)
                IPodStreamingLibrary.shared.ensureArtworkLoaded(for: track)
            } else if isVideoTrack {
                beginTrackingVideoSession(for: track, isFavoriteSeed: shouldRecordCurrentVideoAsFavorite)
                IPodVideoLibrary.shared.recordVideoWatch(track: track, recordAsFavorite: shouldRecordCurrentVideoAsFavorite)
                IPodVideoLibrary.shared.ensureArtworkLoaded(for: track)
            } else {
                finalizeVideoSessionEngagement(didReachEnd: false, allowQuickSkip: true)
            }
        }

        if isVideoTrack {
            IPodVideoLibrary.shared.resolvePlayableVideo(
                for: track,
                forceRefresh: isWatchdogRetry,
                preferAlternateClient: isWatchdogRetry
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
                    }
                    self.currentVideoStream = stream
                    let chosenQuality = stream.defaultPortraitQuality
                    self.activeVideoQuality = chosenQuality
                    self.screenView.updateVideoPresentationState(
                        isVideo: true,
                        audioOnly: self.isVideoAudioOnlyMode,
                        qualityLabel: chosenQuality.label
                    )
                    if self.isLandscapeVideoFullscreen {
                        self.videoFullscreenOverlay.updateMetadata(title: updatedTrack.title, channel: updatedTrack.artist)
                        if self.isCurrentTrackLiveVideo(updatedTrack, item: nil) {
                            self.videoFullscreenOverlay.updateLiveProgress(fraction: 1.0, isAtLiveEdge: true, behindLiveSeconds: 0)
                        }
                    }
                    self.currentStreamFallbacks = stream.fallbackCandidates
                    let playbackURL: URL
                    let playbackUA: String
                    if self.isVideoAudioOnlyMode, let audioURL = stream.audioOnlyURL {
                        playbackURL = audioURL
                        playbackUA = stream.audioOnlyUserAgent ?? stream.userAgent
                    } else if let direct = chosenQuality.resolvedPlaybackURL() {
                        playbackURL = direct
                        playbackUA = chosenQuality.userAgent ?? stream.userAgent
                    } else {
                        playbackURL = stream.url
                        playbackUA = stream.userAgent
                    }
                    self.startAVPlayer(with: playbackURL, userAgent: playbackUA, track: updatedTrack, resumeFromSeconds: resumeFromSeconds)
                case .failed(let reason):
                    if !isWatchdogRetry && !self.didTryAndroidFallbackForCurrentTrack {
                        self.didTryAndroidFallbackForCurrentTrack = true
                        IPodVideoLibrary.shared.invalidateCachedStream(for: track)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                            guard let self = self,
                                  self.currentQueue.indices.contains(self.currentTrackIndex),
                                  self.currentQueue[self.currentTrackIndex].id == track.id else { return }
                            self.playTrack(at: self.currentTrackIndex, transitionDirection: 0, resumeFromSeconds: resumeFromSeconds, isWatchdogRetry: true)
                        }
                        return
                    }
                    self.clearTrackedVideoSession()
                    self.screenView.setVideoBuffering(false)
                    self.screenView.showStatusBanner("Video failed: \(reason)")
                    if self.currentQueue.count > 1 {
                        self.playNextTrack()
                    } else {
                        self.isPlaying = false
                        self.screenView.updatePlayState(isPlaying: false)
                        self.videoFullscreenOverlay.updatePlayState(isPlaying: false)
                    }
                }
            }
            return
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
                    if !isWatchdogRetry && !self.didTryAndroidFallbackForCurrentTrack {
                        self.didTryAndroidFallbackForCurrentTrack = true
                        IPodStreamingLibrary.shared.invalidateCachedURL(for: track)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                            guard let self = self,
                                  self.currentQueue.indices.contains(self.currentTrackIndex),
                                  self.currentQueue[self.currentTrackIndex].id == track.id else { return }
                            self.playTrack(at: self.currentTrackIndex, transitionDirection: 0, resumeFromSeconds: resumeFromSeconds, isWatchdogRetry: true)
                        }
                        return
                    }
                    self.screenView.showStatusBanner("Playback failed: \(reason)")
                    self.playNextTrack()
                }
            }
            return
        }

        if track.id.hasPrefix("radio_") {
            IPodRadioLibrary.shared.resolvePlayableRadioStream(
                for: track,
                forceRefresh: isWatchdogRetry
            ) { [weak self] resolvedURL, resolvedUA in
                guard let self = self else { return }
                guard self.currentQueue.indices.contains(self.currentTrackIndex),
                      self.currentQueue[self.currentTrackIndex].id == track.id else { return }
                if let url = resolvedURL ?? track.assetURL {
                    self.startAVPlayer(with: url, userAgent: resolvedUA, track: track, resumeFromSeconds: resumeFromSeconds)
                } else {
                    self.isPlaying = false
                    self.screenView.updatePlayState(isPlaying: false)
                    self.screenView.showStatusBanner("Radio stream unavailable")
                }
            }
            return
        }

        if let url = track.assetURL {
            let effectiveResume: Double
            if resumeFromSeconds <= 0 && !isWatchdogRetry && IPodPodcastLibrary.isEpisodeTrackId(track.id) {
                IPodPodcastLibrary.shared.recordShowListen(forEpisodeTrackId: track.id)
                effectiveResume = IPodPodcastLibrary.shared.savedProgress(forEpisodeTrackId: track.id)
            } else {
                effectiveResume = resumeFromSeconds
            }
            startAVPlayer(with: url, userAgent: nil, track: track, resumeFromSeconds: effectiveResume)
        } else {
            isPlaying = false
            screenView.updatePlayState(isPlaying: false)
            screenView.showStatusBanner("Playback failed: Missing audio URL")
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
            if track.id.hasPrefix("radio_") {
                radioSessionStartRawOffset = nil
                item.preferredForwardBufferDuration = 4.0
            } else if IPodVideoLibrary.isVideoTrackId(track.id) {
                item.preferredForwardBufferDuration = 12.0
            } else {
                item.preferredForwardBufferDuration = 20.0
            }
        }
        if IPodVideoLibrary.isVideoTrackId(track.id) && !isVideoAudioOnlyMode,
           let q = activeVideoQuality {
            if (q.hlsManifestBody == nil && q.directURL == nil) || q.id == "auto" {
                item.preferredMaximumResolution = q.maxSize
                item.preferredPeakBitRate = 0
            } else {
                item.preferredMaximumResolution = .zero
                item.preferredPeakBitRate = 0
            }
        }

        let avPlayer = AVPlayer(playerItem: item)
        avPlayer.automaticallyWaitsToMinimizeStalling = true
        avPlayer.preventsDisplaySleepDuringVideoPlayback = false
        avPlayer.volume = sleepVolumeScale
        currentPlayerURL = url
        player = avPlayer

        if IPodVideoLibrary.isVideoTrackId(track.id) && !isVideoAudioOnlyMode {
            attachVideoPlayer(avPlayer, toLandscape: isLandscapeVideoFullscreen)
        } else {
            attachVideoPlayer(nil, toLandscape: false)
        }

        if resumeFromSeconds > 1.0 {
            let seekTarget = CMTime(seconds: resumeFromSeconds, preferredTimescale: 600)
            player?.seek(to: seekTarget, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                if self?.isPlaying == true {
                    self?.player?.play()
                }
            }
        } else if isPlaying {
            player?.play()
        }

        itemStatusObserver = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard self.currentQueue.indices.contains(self.currentTrackIndex),
                      self.currentQueue[self.currentTrackIndex].id == track.id else { return }

                switch observedItem.status {
                case .readyToPlay:
                    self.endAudioTransitionBackgroundTask()
                    self.screenView.setVideoBuffering(false)
                    self.videoFullscreenOverlay.setBuffering(false)
                    if IPodVideoLibrary.isVideoTrackId(track.id) && self.isVideoAudioOnlyMode {
                        for itemTrack in observedItem.tracks where itemTrack.assetTrack?.mediaType == .video {
                            itemTrack.isEnabled = false
                        }
                    }
                    let dur = CMTimeGetSeconds(observedItem.duration)
                    if dur.isFinite && dur > 0 {
                        self.updateNowPlayingInfo(track: track, elapsed: max(0, CMTimeGetSeconds(observedItem.currentTime())))
                    }
                    let presSize = observedItem.presentationSize
                    if IPodVideoLibrary.isVideoTrackId(track.id) && presSize.width > 1 && presSize.height > 1 {
                        self.screenView.updatePortraitVideoAspectRatio(presSize.width / presSize.height)
                    }
                case .failed:
                    self.endAudioTransitionBackgroundTask()
                    self.screenView.setVideoBuffering(false)
                    self.videoFullscreenOverlay.setBuffering(false)
                    self.handlePlayerItemFailure(for: track, item: observedItem)
                default:
                    break
                }
            }
        }

        itemPresentationSizeObserver = item.observe(\.presentationSize, options: [.initial, .new]) { [weak self] observedItem, _ in
            DispatchQueue.main.async {
                guard let self = self,
                      IPodVideoLibrary.isVideoTrackId(track.id),
                      self.currentQueue.indices.contains(self.currentTrackIndex),
                      self.currentQueue[self.currentTrackIndex].id == track.id else { return }
                let size = observedItem.presentationSize
                if size.width > 1 && size.height > 1 {
                    self.screenView.updatePortraitVideoAspectRatio(size.width / size.height)
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            self?.finalizeVideoSessionEngagement(didReachEnd: true, allowQuickSkip: false)
            self?.playNextTrack()
        }

        stallObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemPlaybackStalled,
            object: item,
            queue: .main
        ) { [weak self] _ in
            guard let self = self, self.isPlaying else { return }
            let rawSec = self.player.map { CMTimeGetSeconds($0.currentTime()) } ?? 0
            let safeRaw = rawSec.isFinite ? rawSec : max(0, self.lastObservedElapsed)
            let displayElapsed = self.currentDisplayElapsed(for: track, rawPlayerElapsed: safeRaw)
            self.updateNowPlayingInfo(track: track, elapsed: displayElapsed)
            // Give AVPlayer a chance to buffer & resume smoothly instead of tearing it down immediately
            if self.player?.rate == 0 && item.isPlaybackLikelyToKeepUp {
                self.player?.play()
            }
        }

        playerTimeControlObserver = avPlayer.observe(\.timeControlStatus, options: [.new]) { [weak self] observedPlayer, _ in
            DispatchQueue.main.async {
                guard let self = self,
                      self.player === observedPlayer,
                      self.currentQueue.indices.contains(self.currentTrackIndex),
                      self.currentQueue[self.currentTrackIndex].id == track.id else { return }
                if self.isPlaying && CACurrentMediaTime() < self.audioHandoffBypassUntil && observedPlayer.timeControlStatus != .playing {
                    observedPlayer.automaticallyWaitsToMinimizeStalling = false
                    observedPlayer.playImmediately(atRate: 1.0)
                }
                if track.id.hasPrefix("radio_") && observedPlayer.timeControlStatus == .playing && item.preferredForwardBufferDuration < 12.0 {
                    item.preferredForwardBufferDuration = 12.0
                }
                let rawSec = CMTimeGetSeconds(observedPlayer.currentTime())
                let safeRaw = rawSec.isFinite ? rawSec : max(0, self.lastObservedElapsed)
                let displayElapsed = self.currentDisplayElapsed(for: track, rawPlayerElapsed: safeRaw)
                self.updateNowPlayingInfo(track: track, elapsed: displayElapsed)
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
        let initialDisplayElapsed = currentDisplayElapsed(for: track, rawPlayerElapsed: resumeFromSeconds)
        if isNowPlayingActive && track.id.hasPrefix("radio_") {
            screenView.updateProgress(elapsed: initialDisplayElapsed, duration: track.duration)
        }
        updateNowPlayingInfo(track: track, elapsed: initialDisplayElapsed)
    }

    private func handlePlayerItemFailure(for track: IPodTrack, item: AVPlayerItem) {
        guard currentQueue.indices.contains(currentTrackIndex),
              currentQueue[currentTrackIndex].id == track.id else { return }

        let curSec = CMTimeGetSeconds(item.currentTime())
        let fallbackSec = lastObservedElapsed > 1.0 ? lastObservedElapsed : 0
        let resumeSec = (curSec.isFinite && curSec > 1.0) ? curSec : fallbackSec

        if !currentStreamFallbacks.isEmpty {
            let nextCandidate = currentStreamFallbacks.removeFirst()
            resetWatchdogState()
            startAVPlayer(with: nextCandidate.url, userAgent: nextCandidate.userAgent, track: track, resumeFromSeconds: resumeSec)
            return
        }

        if track.id.hasPrefix("innertube_") && !didTryAndroidFallbackForCurrentTrack {
            didTryAndroidFallbackForCurrentTrack = true
            IPodStreamingLibrary.shared.invalidateCachedURL(for: track)
            playTrack(at: currentTrackIndex, transitionDirection: 0, resumeFromSeconds: resumeSec, isWatchdogRetry: true)
            return
        }

        if IPodVideoLibrary.isVideoTrackId(track.id) && !didTryAndroidFallbackForCurrentTrack {
            didTryAndroidFallbackForCurrentTrack = true
            IPodVideoLibrary.shared.invalidateCachedStream(for: track)
            playTrack(at: currentTrackIndex, transitionDirection: 0, resumeFromSeconds: resumeSec, isWatchdogRetry: true)
            return
        }

        let errDesc = item.error?.localizedDescription ?? "Stream failed to load"
        triggerWatchdogRecovery(for: track, item: item, failureReason: errDesc)
    }

    private func triggerWatchdogRecovery(for track: IPodTrack, item: AVPlayerItem, failureReason: String? = nil) {
        guard isPlaying, currentQueue.indices.contains(currentTrackIndex),
              currentQueue[currentTrackIndex].id == track.id else { return }

        let currentSec = CMTimeGetSeconds(item.currentTime())
        let safeSec = currentSec.isFinite && currentSec > 0 ? currentSec : max(0, lastObservedElapsed)
        let totalDur = CMTimeGetSeconds(item.duration)

        if totalDur.isFinite && totalDur > 5.0 && safeSec >= totalDur - 2.5 {
            finalizeVideoSessionEngagement(didReachEnd: true, allowQuickSkip: false)
            playNextTrack()
            return
        }

        if !currentStreamFallbacks.isEmpty {
            let nextCandidate = currentStreamFallbacks.removeFirst()
            resetWatchdogState()
            startAVPlayer(with: nextCandidate.url, userAgent: nextCandidate.userAgent, track: track, resumeFromSeconds: safeSec)
            return
        }

        if track.id.hasPrefix("radio_") {
            let rawSec = CMTimeGetSeconds(item.currentTime())
            if rawSec.isFinite && rawSec > 0 {
                radioAccumulatedSeconds += rawSec
            }
            if watchdogRecoveriesForCurrentTrack < 2 {
                watchdogRecoveriesForCurrentTrack += 1
                resetWatchdogState()
                let retryDelay: TimeInterval = (watchdogRecoveriesForCurrentTrack == 1) ? 0.55 : 0.90
                DispatchQueue.main.asyncAfter(deadline: .now() + retryDelay) { [weak self] in
                    guard let self = self,
                          self.isPlaying,
                          self.currentQueue.indices.contains(self.currentTrackIndex),
                          self.currentQueue[self.currentTrackIndex].id == track.id else { return }
                    self.playTrack(at: self.currentTrackIndex, transitionDirection: 0, resumeFromSeconds: 0, isWatchdogRetry: true)
                }
            } else {
                screenView.showStatusBanner("Radio stream unavailable")
            }
            return
        }

        if watchdogRecoveriesForCurrentTrack < 3 {
            watchdogRecoveriesForCurrentTrack += 1
            didTryAndroidFallbackForCurrentTrack = true
            resetWatchdogState()
            if IPodVideoLibrary.isVideoTrackId(track.id) {
                IPodVideoLibrary.shared.invalidateCachedStream(for: track)
            } else {
                IPodStreamingLibrary.shared.invalidateCachedURL(for: track)
            }
            playTrack(at: currentTrackIndex, transitionDirection: 0, resumeFromSeconds: safeSec, isWatchdogRetry: true)
            return
        }

        if let reason = failureReason, !reason.isEmpty {
            screenView.showStatusBanner("Playback failed: \(reason)")
        }
        clearTrackedVideoSession()
        playNextTrack()
    }

    private func beginTrackingVideoSession(for track: IPodTrack, isFavoriteSeed: Bool) {
        if currentVideoSessionTrack?.id != track.id {
            finalizeVideoSessionEngagement(didReachEnd: false, allowQuickSkip: true)
        } else if currentVideoSessionTrack != nil {
            return
        }
        currentVideoSessionTrack = track
        currentVideoSessionIsFavoriteSeed = isFavoriteSeed
        currentVideoAccumulatedWatchSeconds = 0
        currentVideoKnownDuration = track.duration
        currentVideoLastWatchTickAt = 0
        currentVideoDidRewind = false
        currentVideoDidBeginPlayback = false
    }

    private func clearTrackedVideoSession() {
        currentVideoSessionTrack = nil
        currentVideoAccumulatedWatchSeconds = 0
        currentVideoKnownDuration = 0
        currentVideoLastWatchTickAt = 0
        currentVideoDidRewind = false
        currentVideoDidBeginPlayback = false
    }

    private func finalizeVideoSessionEngagement(didReachEnd: Bool, allowQuickSkip: Bool) {
        guard let track = currentVideoSessionTrack, IPodVideoLibrary.isVideoTrackId(track.id) else {
            clearTrackedVideoSession()
            return
        }
        var watched = currentVideoAccumulatedWatchSeconds
        let itemDur = (currentQueue.indices.contains(currentTrackIndex) && currentQueue[currentTrackIndex].id == track.id)
            ? (player?.currentItem.map { CMTimeGetSeconds($0.duration) } ?? 0)
            : 0
        let validItemDur = (itemDur.isFinite && itemDur > 0) ? itemDur : 0
        let duration = max(max(currentVideoKnownDuration, track.duration), validItemDur)
        if didReachEnd && duration > 0 {
            watched = max(watched, duration * 0.85)
        }
        let didRewind = currentVideoDidRewind
        let didBegin = currentVideoDidBeginPlayback
        let isFavSeed = currentVideoSessionIsFavoriteSeed

        clearTrackedVideoSession()

        if didReachEnd {
            IPodVideoLibrary.shared.recordVideoEngagement(
                track: track,
                watchedSeconds: watched,
                duration: duration,
                didReachEnd: true,
                didRewind: didRewind,
                isExplicitFavoriteSeed: isFavSeed
            )
            return
        }

        if allowQuickSkip && didBegin {
            let isQuickSkip = watched < 20.0 && (duration <= 0 ? watched < 12.0 : (watched / duration) < 0.15)
            if isQuickSkip {
                IPodVideoLibrary.shared.recordVideoQuickSkip(track: track, watchedSeconds: watched, duration: duration)
                return
            }
        }

        IPodVideoLibrary.shared.recordVideoEngagement(
            track: track,
            watchedSeconds: watched,
            duration: duration,
            didReachEnd: false,
            didRewind: didRewind,
            isExplicitFavoriteSeed: isFavSeed
        )
    }

    private func enterWheelTimerMode() {
        guard isNowPlayingActive else { return }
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
        syncSleepTimerToLockPod(endTimestamp: 0, totalSeconds: 0)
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
        let totalSec = sleepSetMinutes * 60
        let endTs = Date().timeIntervalSince1970 + TimeInterval(totalSec)
        syncSleepTimerToLockPod(endTimestamp: endTs, totalSeconds: totalSec)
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
                self.syncSleepTimerToLockPod(endTimestamp: 0, totalSeconds: 0)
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
                self.screenView.showStatusBanner("Sleep timer ended • Paused")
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
        if IPodVideoLibrary.isVideoTrackId(track.id), delta <= -2.0, currentVideoSessionTrack?.id == track.id {
            currentVideoDidRewind = true
        }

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

    private func currentDisplayElapsed(for track: IPodTrack, rawPlayerElapsed: Double) -> Double {
        let safeRaw = (rawPlayerElapsed.isFinite && rawPlayerElapsed > 0) ? rawPlayerElapsed : 0
        if track.id.hasPrefix("radio_") {
            if safeRaw > 0 && radioSessionStartRawOffset == nil {
                radioSessionStartRawOffset = safeRaw
            }
            let delta = max(0, safeRaw - (radioSessionStartRawOffset ?? 0))
            return radioAccumulatedSeconds + delta
        }
        return safeRaw
    }

    private func resumeCurrentRadioLive() {
        guard currentQueue.indices.contains(currentTrackIndex) else { return }
        let track = currentQueue[currentTrackIndex]
        guard track.id.hasPrefix("radio_") else { return }
        watchdogRecoveriesForCurrentTrack = 0
        playTrack(at: currentTrackIndex, transitionDirection: 0, resumeFromSeconds: 0, isWatchdogRetry: true)
    }

    private func togglePlayPause() {
        guard let player = player, currentQueue.indices.contains(currentTrackIndex) else {
            return
        }
        let track = currentQueue[currentTrackIndex]
        if track.id.hasPrefix("radio_") {
            if isPlaying {
                let rawSec = CMTimeGetSeconds(player.currentTime())
                if rawSec.isFinite && rawSec > 0 {
                    radioAccumulatedSeconds += max(0, rawSec - (radioSessionStartRawOffset ?? 0))
                }
                radioSessionStartRawOffset = nil
                clearItemObservers()
                resetWatchdogState()
                player.pause()
                player.replaceCurrentItem(with: nil)
                isPlaying = false
                screenView.updatePlayState(isPlaying: false)
                screenView.updateProgress(elapsed: radioAccumulatedSeconds, duration: 0)
                updateNowPlayingInfo(track: track, elapsed: radioAccumulatedSeconds)
            } else {
                resumeCurrentRadioLive()
            }
            return
        }

        if isPlaying {
            saveCurrentPodcastProgressIfNeeded()
            player.pause()
            isPlaying = false
            resetWatchdogState()
        } else {
            player.play()
            isPlaying = true
            resetWatchdogState()
        }
        screenView.updatePlayState(isPlaying: isPlaying)
        videoFullscreenOverlay.updatePlayState(isPlaying: isPlaying)
        let elapsed = CMTimeGetSeconds(player.currentTime())
        updateNowPlayingInfo(track: track, elapsed: elapsed.isFinite ? elapsed : 0)
    }

    private func playNextTrack() {
        guard !currentQueue.isEmpty else { return }
        if isShuffleActive,
           currentTrackIndex == currentQueue.count - 1,
           (currentQueue[currentTrackIndex].id.hasPrefix("innertube_") || IPodVideoLibrary.isVideoTrackId(currentQueue[currentTrackIndex].id)) {
            let active = currentQueue[currentTrackIndex]
            let isVideo = IPodVideoLibrary.isVideoTrackId(active.id)
            if isVideo {
                finalizeVideoSessionEngagement(didReachEnd: false, allowQuickSkip: true)
            }
            screenView.showStatusBanner(isVideo ? "Finding next video..." : "Finding next track...")
            appendRecommendations(for: active, replaceUpcoming: currentQueue.count == 1, playNextOnArrival: true)
            return
        }
        let nextIdx = (currentTrackIndex + 1) % currentQueue.count
        switchToTrack(at: nextIdx, transitionDirection: 1) { [weak self] in
            guard let self = self else { return }
            if self.isShuffleActive && self.currentTrackIndex == self.currentQueue.count - 1 {
                let active = self.currentQueue[self.currentTrackIndex]
                if active.id.hasPrefix("innertube_") || IPodVideoLibrary.isVideoTrackId(active.id) {
                    self.appendRecommendations(for: active, replaceUpcoming: false)
                }
            }
        }
    }

    private func playPreviousTrack() {
        guard !currentQueue.isEmpty else { return }
        let prevIdx = (currentTrackIndex - 1 + currentQueue.count) % currentQueue.count
        switchToTrack(at: prevIdx, transitionDirection: -1)
    }

    private func switchToTrack(at targetIndex: Int, transitionDirection: Int, afterPlay: (() -> Void)? = nil) {
        guard currentQueue.indices.contains(targetIndex) else { return }
        if targetIndex != currentTrackIndex || currentVideoSessionTrack?.id != currentQueue[targetIndex].id {
            finalizeVideoSessionEngagement(didReachEnd: false, allowQuickSkip: true)
        }
        shouldRecordCurrentVideoAsFavorite = false
        currentTrackIndex = targetIndex
        trackChangeSequenceToken &+= 1
        let seq = trackChangeSequenceToken

        if isNowPlayingActive && nowPlayingBarMode == .lyrics && UIApplication.shared.applicationState == .active {
            player?.pause()
            screenView.retractCDForTrackChange { [weak self] in
                guard let self = self, self.trackChangeSequenceToken == seq else { return }
                self.playTrack(at: self.currentTrackIndex, transitionDirection: transitionDirection)
                afterPlay?()
            }
            return
        }

        playTrack(at: currentTrackIndex, transitionDirection: transitionDirection)
        afterPlay?()
    }

    private func prefetchLyricsIfNeeded(for track: IPodTrack) {
        if track.id.hasPrefix("radio_") {
            screenView.applyLyrics(nil, for: track.id, currentElapsed: 0)
            return
        }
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
            if self.isPlaying && player.rate > 0 && track.id.hasPrefix("radio_") {
                IPodRadioLibrary.shared.recordStationListenDuration(forTrackId: track.id, seconds: 0.25)
            }
            let elapsed = CMTimeGetSeconds(player.currentTime())
            let itemDur = CMTimeGetSeconds(item.duration)
            let validDur = (itemDur.isFinite && itemDur > 0) ? itemDur : track.duration

            if elapsed.isFinite {
                let displayElapsed = self.currentDisplayElapsed(for: track, rawPlayerElapsed: elapsed)
                let now = Date().timeIntervalSinceReferenceDate
                if let previewTarget = self.pendingWheelSeekTarget {
                    self.screenView.updateProgress(elapsed: displayElapsed, duration: validDur, previewSeekTarget: previewTarget)
                } else if let commitTarget = self.committingWheelSeekTarget, now < self.committingWheelSeekDeadline {
                    if abs(elapsed - commitTarget) < 1.5 {
                        self.committingWheelSeekTarget = nil
                        self.committingWheelSeekDeadline = 0
                        self.screenView.updateProgress(elapsed: displayElapsed, duration: validDur)
                        if self.isPlaying {
                            self.updateNowPlayingInfo(track: track, elapsed: displayElapsed)
                        }
                    } else {
                        self.screenView.updateProgress(elapsed: commitTarget, duration: validDur)
                    }
                } else {
                    self.committingWheelSeekTarget = nil
                    self.committingWheelSeekDeadline = 0
                    self.screenView.updateProgress(elapsed: displayElapsed, duration: validDur)
                    if self.isPlaying && (CACurrentMediaTime() - self.lastNowPlayingSyncTime >= 1.0) {
                        self.updateNowPlayingInfo(track: track, elapsed: displayElapsed)
                    }
                }
                if self.isLandscapeVideoFullscreen {
                    if self.isCurrentTrackLiveVideo(track, item: item) {
                        if let m = self.liveWindowMetrics(for: item) {
                            if !self.isLiveStreamBehindEdge {
                                if let b = self.liveSeekableBounds(for: item) {
                                    let observed = b.end - elapsed
                                    if observed.isFinite && observed >= 3.0 && observed <= 16.0 {
                                        self.liveEdgeLatency = min(max(observed, 4.0), 14.0)
                                    }
                                }
                                self.videoFullscreenOverlay.updateLiveProgress(fraction: 1.0, isAtLiveEdge: true, behindLiveSeconds: 0)
                            } else if CACurrentMediaTime() >= self.liveSeekHoldUntil {
                                let lag = max(0.0, m.liveNow - elapsed)
                                if lag <= 2.5 {
                                    self.isLiveStreamBehindEdge = false
                                    self.videoFullscreenOverlay.updateLiveProgress(fraction: 1.0, isAtLiveEdge: true, behindLiveSeconds: 0)
                                } else {
                                    let frac = min(max((elapsed - m.safeStart) / m.span, 0.0), 0.980)
                                    self.videoFullscreenOverlay.updateLiveProgress(
                                        fraction: frac,
                                        isAtLiveEdge: false,
                                        behindLiveSeconds: lag
                                    )
                                }
                            }
                        } else {
                            self.videoFullscreenOverlay.updateLiveProgress(fraction: 1.0, isAtLiveEdge: true, behindLiveSeconds: 0)
                        }
                    } else if let landCommit = self.committingLandscapeSeekTarget, now < self.committingLandscapeSeekDeadline {
                        if abs(elapsed - landCommit) < 1.5 {
                            self.committingLandscapeSeekTarget = nil
                            self.committingLandscapeSeekDeadline = 0
                            self.videoFullscreenOverlay.updateProgress(elapsed: displayElapsed, duration: validDur)
                        } else {
                            self.videoFullscreenOverlay.updateProgress(elapsed: landCommit, duration: validDur)
                        }
                    } else {
                        self.committingLandscapeSeekTarget = nil
                        self.committingLandscapeSeekDeadline = 0
                        self.videoFullscreenOverlay.updateProgress(elapsed: displayElapsed, duration: validDur)
                    }
                }
                if IPodVideoLibrary.isVideoTrackId(track.id) && self.currentVideoSessionTrack?.id == track.id {
                    self.currentVideoKnownDuration = validDur
                    if self.isPlaying && player.rate > 0.01 {
                        self.currentVideoDidBeginPlayback = true
                        let tickNow = CACurrentMediaTime()
                        if self.currentVideoLastWatchTickAt > 0 {
                            let delta = min(1.5, max(0.0, tickNow - self.currentVideoLastWatchTickAt))
                            self.currentVideoAccumulatedWatchSeconds += delta
                        }
                        self.currentVideoLastWatchTickAt = tickNow
                    } else {
                        self.currentVideoLastWatchTickAt = 0
                    }
                }
                if IPodVideoLibrary.isVideoTrackId(track.id) && !self.isVideoAudioOnlyMode {
                    let isBuffering = self.isPlaying && (item.status != .readyToPlay || (player.rate == 0 && !item.isPlaybackLikelyToKeepUp))
                    self.screenView.setVideoBuffering(isBuffering)
                    self.videoFullscreenOverlay.setBuffering(self.isLandscapeVideoFullscreen && isBuffering)
                } else {
                    self.screenView.setVideoBuffering(false)
                    self.videoFullscreenOverlay.setBuffering(false)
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
        let itemDur = CMTimeGetSeconds(player?.currentItem?.duration ?? .invalid)
        let totalDuration = (itemDur.isFinite && itemDur > 0) ? itemDur : track.duration
        let isActivelyPlaying: Bool
        if let activePlayer = player {
            isActivelyPlaying = isPlaying && activePlayer.rate > 0.01
        } else {
            isActivelyPlaying = false
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: totalDuration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: isActivelyPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyPlaybackQueueIndex: max(0, currentTrackIndex),
            MPNowPlayingInfoPropertyPlaybackQueueCount: max(1, currentQueue.count)
        ]
        if let art = track.artworkImage {
            if lastNowPlayingArtworkImage !== art || cachedNowPlayingArtwork == nil {
                lastNowPlayingArtworkImage = art
                cachedNowPlayingArtwork = MPMediaItemArtwork(boundsSize: art.size) { _ in art }
            }
            if let mpArt = cachedNowPlayingArtwork {
                info[MPMediaItemPropertyArtwork] = mpArt
            }
        } else {
            lastNowPlayingArtworkImage = nil
            cachedNowPlayingArtwork = nil
        }
        lastNowPlayingSyncTime = CACurrentMediaTime()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func consumeLockPodUnlockLaunchMarker() -> Bool {
        let tmpDir = NSTemporaryDirectory()
        let path = (tmpDir as NSString).appendingPathComponent("lockpod_unlock_ts")
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else { return false }
        defer { try? fm.removeItem(atPath: path) }
        if let raw = try? String(contentsOfFile: path, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
           let ts = Double(raw) {
            return (CFAbsoluteTimeGetCurrent() - ts) < 6.0
        }
        return true
    }

    private func consumeLockPodShuffleLaunchMarker() -> Bool {
        let tmpDir = NSTemporaryDirectory()
        let path = (tmpDir as NSString).appendingPathComponent("lockpod_shuffle_ts")
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else { return false }
        defer { try? fm.removeItem(atPath: path) }
        if let raw = try? String(contentsOfFile: path, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
           let ts = Double(raw) {
            return (CFAbsoluteTimeGetCurrent() - ts) < 8.0
        }
        return true
    }

    private func handleShuffleSongsRequestFromLockPod() {
        _ = consumeLockPodShuffleLaunchMarker()
        hasStartedLaunchBoot = true
        hasFinishedLaunchBoot = true
        screenView.skipLaunchBootOverlaySynchronously()
        guard player == nil else { return }
        setupAudioSession()
        let allSongs = IPodMusicLibrary.shared.allTracks
        if !allSongs.isEmpty {
            pendingShuffleAllSongsOnLibraryLoad = false
            triggerShuffleLocalSongs(tracks: allSongs)
        } else if !isMusicLibraryLoaded {
            pendingShuffleAllSongsOnLibraryLoad = true
        }
    }

    private func postAppReadyToLockPod() {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName("com.local.ipod.appReadyOnScreen" as CFString),
            nil,
            nil,
            true
        )
    }

    private func syncLandscapeVideoModeToLockPod(_ active: Bool) {
        let name = active ? "com.local.ipod.videoLandscape.1" : "com.local.ipod.videoLandscape.0"
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(name as CFString),
            nil,
            nil,
            true
        )
    }

    private func registerLockPodWillUnlockObserverIfNeeded() {
        Self.activeLockPodObserverTarget = self
        guard !Self.hasRegisteredLockPodUnlockObserver else { return }
        Self.hasRegisteredLockPodUnlockObserver = true
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            nil,
            { _, _, _, _, _ in
                DispatchQueue.main.async {
                    IPodViewController.activeLockPodObserverTarget?.handleWillUnlockFromLockPod()
                }
            },
            "com.local.ipod.willUnlockFromLockPod" as CFString,
            nil,
            .deliverImmediately
        )
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            nil,
            { _, _, _, _, _ in
                DispatchQueue.main.async {
                    IPodViewController.activeLockPodObserverTarget?.handleShuffleSongsRequestFromLockPod()
                }
            },
            "com.local.ipod.shuffleSongsRequest" as CFString,
            nil,
            .deliverImmediately
        )
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            nil,
            { _, _, _, _, _ in
                DispatchQueue.main.async {
                    IPodViewController.activeLockPodObserverTarget?.toggleAudioOutputFromShortcut(showBanner: false)
                }
            },
            "com.local.ipod.toggleAudioOutput" as CFString,
            nil,
            .deliverImmediately
        )
    }

    private func makeAudioOutputModalAction() -> IPodLCDModalAction {
        let onSpeaker = IPodAppearancePreferences.shared.isSpeakerOutputEnabled
        return IPodLCDModalAction(
            title: onSpeaker ? "Headset" : "Speaker",
            style: .primary,
            iconKind: onSpeaker ? .headphones : .speaker
        ) { [weak self] _ in
            guard let self = self else { return }
            self.screenView.setNowPlayingArtworkPressed(false, animated: true)
            self.toggleAudioOutputFromShortcut(showBanner: true)
        }
    }

    private func toggleAudioOutputFromShortcut(showBanner: Bool) {
        guard currentHeadsetConnected() else {
            screenView.updateAudioOutputIcon(isSpeaker: IPodAppearancePreferences.shared.isSpeakerOutputEnabled, isHeadsetConnected: false)
            return
        }
        let nextSpeaker = !IPodAppearancePreferences.shared.isSpeakerOutputEnabled
        IPodAppearancePreferences.shared.isSpeakerOutputEnabled = nextSpeaker
        applyAudioOutputRouting(preservePlayback: true)
        screenView.updateAudioOutputIcon(isSpeaker: nextSpeaker, isHeadsetConnected: true)
        syncAppearanceToLockPod()
        if showBanner {
            screenView.showStatusBanner(nextSpeaker ? "Output: Speaker" : "Output: Headset")
        }
    }

    private func beginShortScreenLockBackgroundTask() {
        if screenLockBackgroundTask != .invalid {
            return
        }
        screenLockBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "LockPodAudioOnly") { [weak self] in
            self?.endShortScreenLockBackgroundTask()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.endShortScreenLockBackgroundTask()
        }
    }

    private func endShortScreenLockBackgroundTask() {
        guard screenLockBackgroundTask != .invalid else { return }
        let taskId = screenLockBackgroundTask
        screenLockBackgroundTask = .invalid
        UIApplication.shared.endBackgroundTask(taskId)
    }

    private func beginAudioTransitionBackgroundTask() {
        guard UIApplication.shared.applicationState != .active else { return }
        if audioTransitionBackgroundTask != .invalid {
            return
        }
        audioTransitionBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "IPodAudioTrackSwitch") { [weak self] in
            self?.endAudioTransitionBackgroundTask()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 12.0) { [weak self] in
            self?.endAudioTransitionBackgroundTask()
        }
    }

    private func endAudioTransitionBackgroundTask() {
        guard audioTransitionBackgroundTask != .invalid else { return }
        let taskId = audioTransitionBackgroundTask
        audioTransitionBackgroundTask = .invalid
        UIApplication.shared.endBackgroundTask(taskId)
    }

    private func ensureAudioKeepsPlayingDuringLockTransition() {
        guard isPlaying, let p = player else { return }
        if p.rate == 0 {
            p.play()
        }
    }

    private func handleWillUnlockFromLockPod() {
        pendingLockScreenAudioOnlyWorkItem?.cancel()
        pendingLockScreenAudioOnlyWorkItem = nil
        endShortScreenLockBackgroundTask()
        temporarilyKeepAudioFlowingDuringSurfaceHandoff(player)
        if UIApplication.shared.applicationState == .active {
            restoreVideoFromScreenLockAudioOnlyIfNeeded()
        } else {
            prepareVideoAudioOnlyVisualForUnlock()
        }
    }

    @objc private func handleAppWillEnterForegroundForVideo() {
        pendingLockScreenAudioOnlyWorkItem?.cancel()
        pendingLockScreenAudioOnlyWorkItem = nil
        endShortScreenLockBackgroundTask()
        restoreVideoFromScreenLockAudioOnlyIfNeeded()
    }

    @objc private func handleAppDidBecomeActiveForLockPod() {
        pendingLockScreenAudioOnlyWorkItem?.cancel()
        pendingLockScreenAudioOnlyWorkItem = nil
        endShortScreenLockBackgroundTask()
        restoreVideoFromScreenLockAudioOnlyIfNeeded()
        if isAwaitingDeferredVideoSurfaceRebind {
            scheduleDeferredUnlockVideoSurfaceRebind(delay: 0.32)
        } else {
            ensureActiveVideoSurfaceBoundIfNeeded()
        }
        ensureAudioKeepsPlayingDuringLockTransition()
        if !isLandscapeVideoFullscreen {
            syncLandscapeVideoModeToLockPod(false)
        }
        postAppReadyToLockPod()
    }

    private func prepareVideoAudioOnlyVisualForUnlock() {
        screenView.clearFrozenPortraitVideoFrame()
        guard didAutoEnterAudioOnlyForScreenLock,
              currentQueue.indices.contains(currentTrackIndex),
              IPodVideoLibrary.isVideoTrackId(currentQueue[currentTrackIndex].id) else {
            return
        }
        screenView.updateVideoPresentationState(
            isVideo: true,
            audioOnly: false,
            qualityLabel: activeVideoQuality?.label ?? "360p"
        )
    }

    @objc private func handleAppDidEnterBackgroundForVideo() {
        saveCurrentPodcastProgressIfNeeded()
        pendingLockScreenAudioOnlyWorkItem?.cancel()
        pendingLockScreenAudioOnlyWorkItem = nil
        guard currentQueue.indices.contains(currentTrackIndex),
              IPodVideoLibrary.isVideoTrackId(currentQueue[currentTrackIndex].id) else {
            syncLandscapeVideoModeToLockPod(false)
            return
        }
        beginShortScreenLockBackgroundTask()
        let wasLandscape = isLandscapeVideoFullscreen
        syncLandscapeVideoModeToLockPod(wasLandscape)
        if !isVideoAudioOnlyMode {
            enterAudioOnlyForScreenLock(updateVisualUIImmediately: true)
        } else if didAutoEnterAudioOnlyForScreenLock {
            finalizeAudioOnlyVisualBehindCurtainIfNeeded()
        }
        ensureAudioKeepsPlayingDuringLockTransition()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.ensureAudioKeepsPlayingDuringLockTransition()
        }
    }

    private func finalizeAudioOnlyVisualBehindCurtainIfNeeded() {
        screenView.clearFrozenPortraitVideoFrame()
        guard didAutoEnterAudioOnlyForScreenLock,
              isVideoAudioOnlyMode,
              currentQueue.indices.contains(currentTrackIndex),
              IPodVideoLibrary.isVideoTrackId(currentQueue[currentTrackIndex].id) else {
            return
        }
        screenView.updateVideoPresentationState(
            isVideo: true,
            audioOnly: true,
            qualityLabel: activeVideoQuality?.label ?? "360p"
        )
        screenView.setVideoBuffering(false)
        updateIdleTimerForLyrics()
        ensureAudioKeepsPlayingDuringLockTransition()
    }

    private func enterAudioOnlyForScreenLock(updateVisualUIImmediately: Bool = true) {
        guard currentQueue.indices.contains(currentTrackIndex),
              IPodVideoLibrary.isVideoTrackId(currentQueue[currentTrackIndex].id) else {
            return
        }
        let wasPlaying = isPlaying
        if isLandscapeVideoFullscreen {
            landscapeTransitionToken += 1
            activeLandscapeTransitionSnap?.removeFromSuperview()
            activeLandscapeTransitionSnap = nil
            isLandscapeVideoFullscreen = false
            videoFullscreenOverlay.dismissOverlay()
            ambientGlowImageView.isHidden = false
            mirrorContainerView.isHidden = false
            screenView.isHidden = false
            clickWheel.isHidden = false
            screenView.alpha = 1.0
            clickWheel.alpha = 1.0
            screenView.transform = .identity
            applyGlowColors(currentGlowColor)
            NSLayoutConstraint.activate(portraitShellConstraints)
            rotateInterface(to: .portrait)
            view.setNeedsLayout()
            view.layoutIfNeeded()
        }

        didAutoEnterAudioOnlyForScreenLock = true
        isVideoAudioOnlyMode = true
        unlockVideoSurfaceToken &+= 1
        isAwaitingDeferredVideoSurfaceRebind = false
        player?.preventsDisplaySleepDuringVideoPlayback = false
        UIApplication.shared.isIdleTimerDisabled = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        attachVideoPlayer(nil, toLandscape: false)
        CATransaction.commit()
        if updateVisualUIImmediately {
            screenView.clearFrozenPortraitVideoFrame()
            screenView.updateVideoPresentationState(
                isVideo: true,
                audioOnly: true,
                qualityLabel: activeVideoQuality?.label ?? "360p"
            )
            screenView.setVideoBuffering(false)
        }
        updateIdleTimerForLyrics()
        if wasPlaying {
            ensureAudioKeepsPlayingDuringLockTransition()
        }
    }

    private func restoreVideoFromScreenLockAudioOnlyIfNeeded() {
        screenView.clearFrozenPortraitVideoFrame()
        guard didAutoEnterAudioOnlyForScreenLock else { return }
        didAutoEnterAudioOnlyForScreenLock = false
        guard currentQueue.indices.contains(currentTrackIndex),
              IPodVideoLibrary.isVideoTrackId(currentQueue[currentTrackIndex].id),
              isVideoAudioOnlyMode else {
            updateIdleTimerForLyrics()
            return
        }
        isVideoAudioOnlyMode = false
        let track = currentQueue[currentTrackIndex]
        screenView.updateVideoPresentationState(
            isVideo: true,
            audioOnly: false,
            qualityLabel: activeVideoQuality?.label ?? "360p"
        )
        let hasVideoTrack = player?.currentItem?.tracks.contains(where: { $0.assetTrack?.mediaType == .video }) ?? false
        if hasVideoTrack || player != nil {
            isAwaitingDeferredVideoSurfaceRebind = true
            temporarilyKeepAudioFlowingDuringSurfaceHandoff(player, duration: 1.8)
            scheduleDeferredUnlockVideoSurfaceRebind(delay: 0.35)
        } else if let stream = currentVideoStream {
            let isLiveVideo = isCurrentTrackLiveVideo(track, item: player?.currentItem)
            let rawSec = player.map { CMTimeGetSeconds($0.currentTime()) } ?? 0
            let resumeSec = isLiveVideo ? 0 : ((rawSec.isFinite && rawSec > 0) ? rawSec : max(0, lastObservedElapsed))
            let wasPlaying = isPlaying
            let targetQuality = activeVideoQuality ?? stream.defaultPortraitQuality
            let targetURL = targetQuality.resolvedPlaybackURL() ?? stream.url
            let targetUA = targetQuality.userAgent ?? stream.userAgent
            startAVPlayer(with: targetURL, userAgent: targetUA, track: track, resumeFromSeconds: resumeSec)
            if !wasPlaying {
                player?.pause()
                isPlaying = false
                screenView.updatePlayState(isPlaying: false)
            }
        }
        updateIdleTimerForLyrics()
        ensureAudioKeepsPlayingDuringLockTransition()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            self?.ensureAudioKeepsPlayingDuringLockTransition()
        }
    }

    private func scheduleDeferredUnlockVideoSurfaceRebind(delay: TimeInterval) {
        unlockVideoSurfaceToken &+= 1
        let surfaceTok = unlockVideoSurfaceToken
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self,
                  self.unlockVideoSurfaceToken == surfaceTok else { return }
            self.isAwaitingDeferredVideoSurfaceRebind = false
            guard !self.isVideoAudioOnlyMode,
                  self.currentQueue.indices.contains(self.currentTrackIndex),
                  IPodVideoLibrary.isVideoTrackId(self.currentQueue[self.currentTrackIndex].id) else { return }
            self.temporarilyKeepAudioFlowingDuringSurfaceHandoff(self.player, duration: 1.2)
            self.attachVideoPlayer(self.player, toLandscape: self.isLandscapeVideoFullscreen)
            if self.isPlaying, let p = self.player {
                p.automaticallyWaitsToMinimizeStalling = false
                p.playImmediately(atRate: 1.0)
            }
        }
    }

    private func syncAppearanceToLockPod() {
        UserDefaults.standard.set(screenView.theme.storageKey, forKey: "ipod_color_theme")
        UserDefaults.standard.set(isAmbientGlowEnabled, forKey: "ipod_ambient_glow_enabled")
        UserDefaults.standard.set(lastKnownHeadsetConnected, forKey: "ipod_headset_connected")
        IPodAppearancePreferences.shared.persistAllToUserDefaults()
        UserDefaults.standard.synchronize()
        CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)

        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let glowFlag = isAmbientGlowEnabled ? "1" : "0"
        let stateName = "com.local.ipod.sync.\(screenView.theme.storageKey).\(glowFlag)" as CFString
        let outName = (IPodAppearancePreferences.shared.isSpeakerOutputEnabled
            ? "com.local.ipod.output.speaker"
            : "com.local.ipod.output.headset") as CFString
        CFNotificationCenterPostNotification(center, CFNotificationName(stateName), nil, nil, true)
        CFNotificationCenterPostNotification(center, CFNotificationName(outName), nil, nil, true)
        CFNotificationCenterPostNotification(center, CFNotificationName("com.local.ipod.themeDidChange" as CFString), nil, nil, true)
    }

    private func syncSleepTimerToLockPod(endTimestamp: TimeInterval, totalSeconds: Int) {
        UserDefaults.standard.set(endTimestamp, forKey: "ipod_sleep_timer_end_ts")
        UserDefaults.standard.set(totalSeconds, forKey: "ipod_sleep_timer_total_sec")
        UserDefaults.standard.synchronize()
        CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName("com.local.ipod.sleepTimerDidChange" as CFString),
            nil,
            nil,
            true
        )
    }

    private func triggerQuickShuffleSongsFromRemote() {
        setupAudioSession()
        let allSongs = IPodMusicLibrary.shared.allTracks
        if !allSongs.isEmpty {
            pendingShuffleAllSongsOnLibraryLoad = false
            triggerShuffleLocalSongs(tracks: allSongs)
        } else if !isMusicLibraryLoaded {
            pendingShuffleAllSongsOnLibraryLoad = true
        }
    }

    private func setupRemoteCommands() {
        let cc = MPRemoteCommandCenter.shared()
        cc.playCommand.isEnabled = true
        cc.playCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if self.player == nil {
                    self.triggerQuickShuffleSongsFromRemote()
                } else if !self.isPlaying {
                    self.togglePlayPause()
                }
            }
            return .success
        }
        cc.pauseCommand.isEnabled = true
        cc.pauseCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if self.isPlaying { self.togglePlayPause() }
            }
            return .success
        }
        cc.togglePlayPauseCommand.isEnabled = true
        cc.togglePlayPauseCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if self.player == nil {
                    self.triggerQuickShuffleSongsFromRemote()
                } else {
                    self.togglePlayPause()
                }
            }
            return .success
        }
        cc.nextTrackCommand.isEnabled = true
        cc.nextTrackCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.beginAudioTransitionBackgroundTask()
                self.playNextTrack()
            }
            return .success
        }
        cc.previousTrackCommand.isEnabled = true
        cc.previousTrackCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.beginAudioTransitionBackgroundTask()
                self.playPreviousTrack()
            }
            return .success
        }
    }

    // MARK: - Playlist Cover Image Picker
    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true)
    }

    func imagePickerController(
        _ picker: UIImagePickerController,
        didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
    ) {
        let chosenImage = (info[.editedImage] as? UIImage) ?? (info[.originalImage] as? UIImage)
        let pid = pendingCoverEditPlaylistId
        picker.dismiss(animated: true) { [weak self] in
            guard let self = self, let pid = pid, let img = chosenImage else { return }
            if let savedImg = IPodMusicLibrary.shared.setPlaylistCoverImage(playlistId: pid, image: img) {
                self.screenView.updatePlaylistCoverModalPreview(savedImg)
                self.screenView.updateCoverPlaylistArtwork(playlistId: pid, image: savedImg)
                self.screenView.showStatusBanner("Cover updated")
            } else {
                self.screenView.showStatusBanner("Failed to save cover")
            }
        }
    }

    // MARK: - Portrait Video, Landscape Fullscreen & Audio-Only Engine
    private func setupVideoFullscreenCallbacks() {
        videoFullscreenOverlay.onExitFullscreen = { [weak self] in
            self?.exitLandscapeVideoFullscreen()
        }
        videoFullscreenOverlay.onTogglePlayPause = { [weak self] in
            self?.togglePlayPause()
        }
        videoFullscreenOverlay.onSeekBySeconds = { [weak self] delta in
            self?.seekVideoBySecondsImmediate(delta)
        }
        videoFullscreenOverlay.onSeekToFraction = { [weak self] fraction, commit in
            self?.seekVideoToFraction(fraction, commit: commit)
        }
        videoFullscreenOverlay.onNextTrack = { [weak self] in
            self?.playNextTrack()
        }
        videoFullscreenOverlay.onPreviousTrack = { [weak self] in
            self?.playPreviousTrack()
        }
        videoFullscreenOverlay.onJumpToLive = { [weak self] in
            self?.jumpToLiveEdge()
        }
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { [weak self] _ in
            guard let self = self else { return }
            self.bodyGradient.frame = self.view.bounds
            self.videoFullscreenOverlay.layoutIfNeeded()
        }, completion: { [weak self] _ in
            self?.ensureActiveVideoSurfaceBoundIfNeeded()
        })
    }

    private func isCurrentTrackLiveVideo(_ track: IPodTrack, item: AVPlayerItem?) -> Bool {
        guard IPodVideoLibrary.isVideoTrackId(track.id) else { return false }
        if track.duration <= 0 { return true }
        if let item = item {
            let d = CMTimeGetSeconds(item.duration)
            if !d.isFinite || d <= 0 { return true }
        }
        return false
    }

    private func liveSeekableBounds(for item: AVPlayerItem?) -> (start: TimeInterval, end: TimeInterval)? {
        guard let item = item else { return nil }
        for val in item.seekableTimeRanges.reversed() {
            let range = val.timeRangeValue
            let start = CMTimeGetSeconds(range.start)
            let dur = CMTimeGetSeconds(range.duration)
            if start.isFinite && dur.isFinite && dur > 5.0 {
                return (start: start, end: start + dur)
            }
        }
        return nil
    }

    private func liveWindowMetrics(for item: AVPlayerItem?) -> (safeStart: TimeInterval, liveNow: TimeInterval, span: TimeInterval)? {
        guard let b = liveSeekableBounds(for: item) else { return nil }
        let total = b.end - b.start
        let safeStart = total > 10.0 ? (b.start + 2.0) : b.start
        let latency = total > 14.0 ? liveEdgeLatency : min(4.0, total * 0.25)
        let liveNow = max(safeStart + 1.0, b.end - latency)
        let span = max(1.0, liveNow - safeStart)
        return (safeStart: safeStart, liveNow: liveNow, span: span)
    }

    private func jumpToLiveEdge() {
        guard let player = player, currentQueue.indices.contains(currentTrackIndex) else { return }
        resetWatchdogState()
        isLiveStreamBehindEdge = false
        liveSeekHoldUntil = CACurrentMediaTime() + 3.5
        if isLandscapeVideoFullscreen {
            videoFullscreenOverlay.updateLiveProgress(fraction: 1.0, isAtLiveEdge: true, behindLiveSeconds: 0)
        }
        if let b = liveSeekableBounds(for: player.currentItem) {
            let targetSec = max(b.start, b.end - min(5.0, max(1.5, (b.end - b.start) * 0.2)))
            let targetTime = CMTime(seconds: targetSec, preferredTimescale: 600)
            let tol = CMTime(seconds: 1.0, preferredTimescale: 600)
            player.seek(to: targetTime, toleranceBefore: tol, toleranceAfter: tol) { [weak self] _ in
                DispatchQueue.main.async {
                    if self?.isPlaying == true && player.rate == 0 {
                        player.play()
                    }
                }
            }
        }
        if isPlaying && player.rate == 0 {
            player.play()
        }
    }

    private func seekVideoBySecondsImmediate(_ delta: Double) {
        guard let player = player, currentQueue.indices.contains(currentTrackIndex) else { return }
        let track = currentQueue[currentTrackIndex]
        if isCurrentTrackLiveVideo(track, item: player.currentItem) {
            guard let m = liveWindowMetrics(for: player.currentItem) else { return }
            let rawCurrent = CMTimeGetSeconds(player.currentTime())
            let baseSec = (rawCurrent.isFinite && rawCurrent >= m.safeStart) ? rawCurrent : m.liveNow
            let rawTarget = baseSec + delta
            if delta > 0 && rawTarget >= (m.liveNow - 2.5) {
                jumpToLiveEdge()
                return
            }
            let targetSec = min(max(m.safeStart, rawTarget), max(m.safeStart, m.liveNow - 2.0))
            resetWatchdogState()
            isLiveStreamBehindEdge = true
            liveSeekHoldUntil = CACurrentMediaTime() + 2.2
            let frac = min(max((targetSec - m.safeStart) / m.span, 0.0), 0.980)
            let lag = max(1.0, m.liveNow - targetSec)
            if isLandscapeVideoFullscreen {
                videoFullscreenOverlay.updateLiveProgress(fraction: frac, isAtLiveEdge: false, behindLiveSeconds: lag)
            }
            let targetTime = CMTime(seconds: targetSec, preferredTimescale: 600)
            let tol = CMTime(seconds: 1.0, preferredTimescale: 600)
            player.seek(to: targetTime, toleranceBefore: tol, toleranceAfter: tol) { [weak self] _ in
                DispatchQueue.main.async {
                    if self?.isPlaying == true && player.rate == 0 {
                        player.play()
                    }
                }
            }
            return
        }

        let itemDur = player.currentItem.map { CMTimeGetSeconds($0.duration) } ?? track.duration
        let validDur = (itemDur.isFinite && itemDur > 0) ? itemDur : track.duration
        guard validDur > 0 else { return }

        let rawCurrent = CMTimeGetSeconds(player.currentTime())
        let baseSec = (rawCurrent.isFinite && rawCurrent >= 0) ? rawCurrent : max(0.0, lastObservedElapsed)
        let targetSec = min(max(0.0, baseSec + delta), max(0.0, validDur - 0.5))
        if delta <= -2.0, currentVideoSessionTrack?.id == track.id {
            currentVideoDidRewind = true
        }

        resetWatchdogState()
        lastObservedElapsed = targetSec
        committingLandscapeSeekTarget = targetSec
        committingLandscapeSeekDeadline = Date().timeIntervalSinceReferenceDate + 2.5
        screenView.updateProgress(elapsed: targetSec, duration: validDur)
        videoFullscreenOverlay.updateProgress(elapsed: targetSec, duration: validDur)

        let targetTime = CMTime(seconds: targetSec, preferredTimescale: 600)
        player.seek(to: targetTime, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async {
                if self?.isPlaying == true && player.rate == 0 {
                    player.play()
                }
            }
        }
        updateNowPlayingInfo(track: track, elapsed: targetSec)
    }

    private func seekVideoToFraction(_ fraction: Double, commit: Bool) {
        guard let player = player, currentQueue.indices.contains(currentTrackIndex) else { return }
        let track = currentQueue[currentTrackIndex]
        if isCurrentTrackLiveVideo(track, item: player.currentItem) {
            let clamped = min(max(fraction, 0.0), 1.0)
            guard let m = liveWindowMetrics(for: player.currentItem) else {
                if isLandscapeVideoFullscreen {
                    if commit {
                        videoFullscreenOverlay.updateLiveProgress(fraction: 1.0, isAtLiveEdge: true, behindLiveSeconds: 0)
                    } else {
                        videoFullscreenOverlay.previewLiveScrub(isAtLiveEdge: true, behindLiveSeconds: 0)
                    }
                }
                return
            }
            let atEdge = clamped >= 0.985
            let targetSec = min(max(m.safeStart, m.safeStart + m.span * clamped), m.liveNow)
            let lag = atEdge ? 0 : max(1.0, m.liveNow - targetSec)

            if !commit {
                if isLandscapeVideoFullscreen {
                    videoFullscreenOverlay.previewLiveScrub(isAtLiveEdge: atEdge, behindLiveSeconds: lag)
                }
                return
            }
            if atEdge {
                jumpToLiveEdge()
                return
            }
            let commitTarget = min(targetSec, max(m.safeStart, m.liveNow - 2.0))
            let commitLag = max(1.0, m.liveNow - commitTarget)
            resetWatchdogState()
            isLiveStreamBehindEdge = true
            liveSeekHoldUntil = CACurrentMediaTime() + 2.5
            if isLandscapeVideoFullscreen {
                videoFullscreenOverlay.updateLiveProgress(fraction: clamped, isAtLiveEdge: false, behindLiveSeconds: commitLag)
            }
            let targetTime = CMTime(seconds: commitTarget, preferredTimescale: 600)
            let tol = CMTime(seconds: 1.0, preferredTimescale: 600)
            player.seek(to: targetTime, toleranceBefore: tol, toleranceAfter: tol) { [weak self] _ in
                DispatchQueue.main.async {
                    if self?.isPlaying == true && player.rate == 0 {
                        player.play()
                    }
                }
            }
            return
        }

        let itemDur = player.currentItem.map { CMTimeGetSeconds($0.duration) } ?? track.duration
        let validDur = (itemDur.isFinite && itemDur > 0) ? itemDur : track.duration
        guard validDur > 0 else { return }

        let clamped = min(max(fraction, 0.0), 1.0)
        let targetSec = min(max(0.0, validDur * clamped), max(0.0, validDur - 0.5))
        guard commit else { return }
        let currentPos = CMTimeGetSeconds(player.currentTime())
        if currentPos.isFinite && (currentPos - targetSec) >= 2.0 && currentVideoSessionTrack?.id == track.id {
            currentVideoDidRewind = true
        }

        resetWatchdogState()
        lastObservedElapsed = targetSec
        committingLandscapeSeekTarget = targetSec
        committingLandscapeSeekDeadline = Date().timeIntervalSinceReferenceDate + 2.5
        screenView.updateProgress(elapsed: targetSec, duration: validDur)
        videoFullscreenOverlay.updateProgress(elapsed: targetSec, duration: validDur)

        let targetTime = CMTime(seconds: targetSec, preferredTimescale: 600)
        player.seek(to: targetTime, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async {
                if self?.isPlaying == true && player.rate == 0 {
                    player.play()
                }
            }
        }
        updateNowPlayingInfo(track: track, elapsed: targetSec)
    }

    private func temporarilyKeepAudioFlowingDuringSurfaceHandoff(_ avPlayer: AVPlayer?, duration: TimeInterval = 1.2) {
        guard isPlaying, let avPlayer = avPlayer else { return }
        audioHandoffToken &+= 1
        let tok = audioHandoffToken
        audioHandoffBypassUntil = max(audioHandoffBypassUntil, CACurrentMediaTime() + duration)
        avPlayer.automaticallyWaitsToMinimizeStalling = false
        if avPlayer.rate == 0 {
            avPlayer.playImmediately(atRate: 1.0)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self, weak avPlayer] in
            guard let self = self,
                  self.audioHandoffToken == tok,
                  let p = avPlayer,
                  self.player === p else { return }
            p.automaticallyWaitsToMinimizeStalling = true
        }
    }

    private func attachVideoPlayer(_ avPlayer: AVPlayer?, toLandscape: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        guard let avPlayer = avPlayer else {
            screenView.portraitVideoLayer.player = nil
            videoFullscreenOverlay.playerLayer.player = nil
            return
        }
        // Always bind the destination layer BEFORE detaching the source layer so AVPlayer never drops to zero layers
        if toLandscape {
            videoFullscreenOverlay.layoutIfNeeded()
            videoFullscreenOverlay.playerLayer.isHidden = false
            if videoFullscreenOverlay.playerLayer.player !== avPlayer {
                videoFullscreenOverlay.playerLayer.player = avPlayer
            }
            if screenView.portraitVideoLayer.player != nil {
                screenView.portraitVideoLayer.player = nil
            }
        } else {
            screenView.portraitVideoLayer.isHidden = false
            if screenView.portraitVideoLayer.player !== avPlayer {
                screenView.portraitVideoLayer.player = avPlayer
            }
            if videoFullscreenOverlay.playerLayer.player != nil {
                videoFullscreenOverlay.playerLayer.player = nil
            }
        }
    }

    private func ensureActiveVideoSurfaceBoundIfNeeded() {
        guard !isAwaitingDeferredVideoSurfaceRebind else { return }
        guard currentQueue.indices.contains(currentTrackIndex),
              IPodVideoLibrary.isVideoTrackId(currentQueue[currentTrackIndex].id),
              !isVideoAudioOnlyMode,
              let avPlayer = player else {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        if isLandscapeVideoFullscreen {
            videoFullscreenOverlay.layoutIfNeeded()
            videoFullscreenOverlay.playerLayer.isHidden = false
            if videoFullscreenOverlay.playerLayer.player !== avPlayer {
                videoFullscreenOverlay.playerLayer.player = avPlayer
            }
            if screenView.portraitVideoLayer.player != nil {
                screenView.portraitVideoLayer.player = nil
            }
        } else if isNowPlayingActive {
            screenView.layoutIfNeeded()
            screenView.portraitVideoLayer.isHidden = false
            if screenView.portraitVideoLayer.player !== avPlayer {
                screenView.portraitVideoLayer.player = avPlayer
            }
            if videoFullscreenOverlay.playerLayer.player != nil {
                videoFullscreenOverlay.playerLayer.player = nil
            }
        }
    }

    private func enterLandscapeVideoFullscreen() {
        guard currentQueue.indices.contains(currentTrackIndex),
              IPodVideoLibrary.isVideoTrackId(currentQueue[currentTrackIndex].id),
              !isLandscapeVideoFullscreen else {
            return
        }
        landscapeTransitionToken += 1
        let transitionToken = landscapeTransitionToken
        activeLandscapeTransitionSnap?.removeFromSuperview()
        activeLandscapeTransitionSnap = nil

        temporarilyKeepAudioFlowingDuringSurfaceHandoff(player)

        let track = currentQueue[currentTrackIndex]
        isLandscapeVideoFullscreen = true
        isVideoAudioOnlyMode = false
        syncLandscapeVideoModeToLockPod(true)

        let shellSnap = view.snapshotView(afterScreenUpdates: false)
        if let snap = shellSnap {
            snap.frame = view.bounds
            snap.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.insertSubview(snap, belowSubview: videoFullscreenOverlay)
            activeLandscapeTransitionSnap = snap
        }

        NSLayoutConstraint.deactivate(portraitShellConstraints)
        ambientGlowImageView.isHidden = true
        mirrorContainerView.isHidden = true
        screenView.isHidden = true
        clickWheel.isHidden = true
        screenView.transform = .identity

        let isLive = isCurrentTrackLiveVideo(track, item: player?.currentItem)
        videoFullscreenOverlay.alpha = 0.0
        videoFullscreenOverlay.transform = CGAffineTransform(scaleX: 0.96, y: 0.96)
        videoFullscreenOverlay.present(
            title: track.title,
            channel: track.artist,
            isPlaying: isPlaying,
            isLive: isLive
        )
        attachVideoPlayer(player, toLandscape: true)
        if let player = player {
            if isLive {
                if isLiveStreamBehindEdge, let m = liveWindowMetrics(for: player.currentItem) {
                    let cur = CMTimeGetSeconds(player.currentTime())
                    let lag = cur.isFinite ? max(1.0, m.liveNow - cur) : 1.0
                    let frac = cur.isFinite ? min(max((cur - m.safeStart) / m.span, 0.0), 0.980) : 1.0
                    videoFullscreenOverlay.updateLiveProgress(fraction: frac, isAtLiveEdge: false, behindLiveSeconds: lag)
                } else {
                    videoFullscreenOverlay.updateLiveProgress(fraction: 1.0, isAtLiveEdge: true, behindLiveSeconds: 0)
                }
            } else {
                let itemDur = player.currentItem.map { CMTimeGetSeconds($0.duration) } ?? track.duration
                let validDur = (itemDur.isFinite && itemDur > 0) ? itemDur : track.duration
                let elapsed = CMTimeGetSeconds(player.currentTime())
                videoFullscreenOverlay.updateProgress(elapsed: elapsed.isFinite ? elapsed : 0, duration: validDur)
            }
        }
        updateIdleTimerForLyrics()
        let devO = UIDevice.current.orientation
        rotateInterface(to: (devO == .landscapeRight) ? .landscapeLeft : .landscapeRight)

        UIView.animate(
            withDuration: 0.28,
            delay: 0,
            options: [.curveEaseOut, .beginFromCurrentState],
            animations: {
                shellSnap?.alpha = 0.0
                shellSnap?.transform = CGAffineTransform(scaleX: 1.04, y: 1.04)
                self.videoFullscreenOverlay.alpha = 1.0
                self.videoFullscreenOverlay.transform = .identity
            },
            completion: { [weak self] _ in
                shellSnap?.removeFromSuperview()
                guard let self = self, self.landscapeTransitionToken == transitionToken else { return }
                if self.activeLandscapeTransitionSnap === shellSnap {
                    self.activeLandscapeTransitionSnap = nil
                }
                self.ensureActiveVideoSurfaceBoundIfNeeded()
            }
        )
    }

    private func exitLandscapeVideoFullscreen(completion: (() -> Void)? = nil) {
        guard isLandscapeVideoFullscreen else {
            completion?()
            return
        }
        landscapeTransitionToken += 1
        let transitionToken = landscapeTransitionToken
        activeLandscapeTransitionSnap?.removeFromSuperview()
        activeLandscapeTransitionSnap = nil

        temporarilyKeepAudioFlowingDuringSurfaceHandoff(player)

        isLandscapeVideoFullscreen = false
        syncLandscapeVideoModeToLockPod(false)

        let landscapeSnap = videoFullscreenOverlay.snapshotView(afterScreenUpdates: false)
        if let snap = landscapeSnap {
            snap.frame = videoFullscreenOverlay.bounds
            snap.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(snap)
            activeLandscapeTransitionSnap = snap
        }

        ambientGlowImageView.isHidden = false
        mirrorContainerView.isHidden = false
        screenView.isHidden = false
        clickWheel.isHidden = false
        ambientGlowImageView.alpha = 0.0
        mirrorContainerView.alpha = 0.0
        screenView.alpha = 0.0
        clickWheel.alpha = 0.0
        screenView.transform = .identity
        lastGlowSize = .zero
        lastMirrorSize = .zero
        NSLayoutConstraint.activate(portraitShellConstraints)

        updateIdleTimerForLyrics()
        rotateInterface(to: .portrait)
        view.setNeedsLayout()
        view.layoutIfNeeded()

        if currentQueue.indices.contains(currentTrackIndex),
           IPodVideoLibrary.isVideoTrackId(currentQueue[currentTrackIndex].id) {
            screenView.updateVideoPresentationState(
                isVideo: true,
                audioOnly: isVideoAudioOnlyMode,
                qualityLabel: activeVideoQuality?.label ?? "360p"
            )
            attachVideoPlayer(isVideoAudioOnlyMode ? nil : player, toLandscape: false)
        } else {
            attachVideoPlayer(nil, toLandscape: false)
        }
        videoFullscreenOverlay.dismissOverlay(clearPlayer: false)
        screenView.transform = CGAffineTransform(scaleX: 0.96, y: 0.96)

        UIView.animate(
            withDuration: 0.28,
            delay: 0.03,
            options: [.curveEaseOut, .beginFromCurrentState],
            animations: {
                landscapeSnap?.alpha = 0.0
                landscapeSnap?.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
                self.applyGlowColors(self.currentGlowColor)
                self.screenView.alpha = 1.0
                self.clickWheel.alpha = 1.0
                self.screenView.transform = .identity
            },
            completion: { [weak self] _ in
                landscapeSnap?.removeFromSuperview()
                guard let self = self else {
                    completion?()
                    return
                }
                if self.activeLandscapeTransitionSnap === landscapeSnap {
                    self.activeLandscapeTransitionSnap = nil
                }
                if self.landscapeTransitionToken == transitionToken {
                    self.ensureActiveVideoSurfaceBoundIfNeeded()
                }
                completion?()
            }
        )
    }

    private func switchVideoToAudioOnlyMode(_ enabled: Bool) {
        guard currentQueue.indices.contains(currentTrackIndex),
              IPodVideoLibrary.isVideoTrackId(currentQueue[currentTrackIndex].id) else {
            return
        }
        let track = currentQueue[currentTrackIndex]
        didAutoEnterAudioOnlyForScreenLock = false

        if enabled && isLandscapeVideoFullscreen {
            isVideoAudioOnlyMode = true
            exitLandscapeVideoFullscreen()
        } else {
            isVideoAudioOnlyMode = enabled
        }

        screenView.updateVideoPresentationState(
            isVideo: true,
            audioOnly: isVideoAudioOnlyMode,
            qualityLabel: activeVideoQuality?.label ?? "360p"
        )
        updateIdleTimerForLyrics()

        let isLiveVideo = isCurrentTrackLiveVideo(track, item: player?.currentItem)
        let rawSec = player.map { CMTimeGetSeconds($0.currentTime()) } ?? 0
        let resumeSec = isLiveVideo ? 0 : ((rawSec.isFinite && rawSec > 0) ? rawSec : max(0, lastObservedElapsed))
        let wasPlaying = isPlaying

        if isVideoAudioOnlyMode {
            player?.preventsDisplaySleepDuringVideoPlayback = false
            attachVideoPlayer(nil, toLandscape: false)
            screenView.setVideoBuffering(false)

            if let item = player?.currentItem {
                item.preferredMaximumResolution = CGSize(width: 1, height: 1)
            } else if let stream = currentVideoStream {
                let fallbackURL = stream.audioOnlyURL ?? stream.url
                let fallbackUA = stream.audioOnlyUserAgent ?? stream.userAgent
                startAVPlayer(
                    with: fallbackURL,
                    userAgent: fallbackUA,
                    track: track,
                    resumeFromSeconds: resumeSec
                )
                if !wasPlaying {
                    player?.pause()
                    isPlaying = false
                    screenView.updatePlayState(isPlaying: false)
                }
            }
            screenView.showStatusBanner("Audio Only • Screen sleep on")
        } else {
            let hasVideoTrack = player?.currentItem?.tracks.contains(where: { $0.assetTrack?.mediaType == .video }) ?? false
            if hasVideoTrack, let item = player?.currentItem {
                for itemTrack in item.tracks where itemTrack.assetTrack?.mediaType == .video && !itemTrack.isEnabled {
                    itemTrack.isEnabled = true
                }
                if let stream = currentVideoStream {
                    let targetQuality = activeVideoQuality ?? stream.defaultPortraitQuality
                    if targetQuality.resolvedPlaybackURL() == nil || targetQuality.id == "auto" {
                        item.preferredMaximumResolution = targetQuality.maxSize
                    } else {
                        item.preferredMaximumResolution = .zero
                    }
                } else {
                    item.preferredMaximumResolution = .zero
                }
                item.preferredPeakBitRate = 0
                attachVideoPlayer(player, toLandscape: isLandscapeVideoFullscreen)
            } else if let stream = currentVideoStream {
                let targetQuality = activeVideoQuality ?? stream.defaultPortraitQuality
                let targetURL = targetQuality.resolvedPlaybackURL() ?? stream.url
                let targetUA = targetQuality.userAgent ?? stream.userAgent
                startAVPlayer(with: targetURL, userAgent: targetUA, track: track, resumeFromSeconds: resumeSec)
                if !wasPlaying {
                    player?.pause()
                    isPlaying = false
                    screenView.updatePlayState(isPlaying: false)
                }
            } else {
                attachVideoPlayer(player, toLandscape: isLandscapeVideoFullscreen)
            }
            screenView.showStatusBanner("Video Mode")
        }
    }

    private func rotateInterface(to orientation: UIInterfaceOrientation) {
        if #available(iOS 16.0, *) {
            setNeedsUpdateOfSupportedInterfaceOrientations()
            let mask: UIInterfaceOrientationMask = orientation.isLandscape
                ? (orientation == .landscapeLeft ? .landscapeLeft : .landscapeRight)
                : .portrait
            if let scene = view.window?.windowScene {
                let prefs = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: mask)
                scene.requestGeometryUpdate(prefs) { _ in }
            }
        } else {
            UIDevice.current.setValue(orientation.rawValue, forKey: "orientation")
            UIViewController.attemptRotationToDeviceOrientation()
        }
    }
}