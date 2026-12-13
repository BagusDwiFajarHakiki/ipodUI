import UIKit
import AVFoundation

final class IPodVideoPlayerOverlayView: UIView, UIGestureRecognizerDelegate {
    var onExitFullscreen: (() -> Void)?
    var onTogglePlayPause: (() -> Void)?
    var onSeekBySeconds: ((Double) -> Void)?
    var onSeekToFraction: ((Double, Bool) -> Void)?
    var onNextTrack: (() -> Void)?
    var onPreviousTrack: (() -> Void)?
    var onJumpToLive: (() -> Void)?

    private let videoSurfaceView = UIView()
    let playerLayer = AVPlayerLayer()

    private let hudContainer = UIView()
    private let topGradientLayer = CAGradientLayer()
    private let bottomGradientLayer = CAGradientLayer()

    private let titleLabel = UILabel()
    private let channelLabel = UILabel()

    private let prevTrackButton = UIButton(type: .custom)
    private let rewind10Button = UIButton(type: .custom)
    private let playPauseButton = UIButton(type: .custom)
    private let forward10Button = UIButton(type: .custom)
    private let nextTrackButton = UIButton(type: .custom)

    private let timeLabel = UILabel()
    private let liveControl = UIControl()
    private let liveStack = UIStackView()
    private let liveLagLabel = UILabel()
    private let liveDotView = UIView()
    private let liveTextLabel = UILabel()
    private let progressSlider = UISlider()
    private let collapseButton = UIButton(type: .custom)

    private let doubleTapFeedbackLabel = UILabel()
    private let loadingSpinner = UIActivityIndicatorView(style: .whiteLarge)

    private var isCurrentlyPlaying: Bool = false
    private var isScrubbing: Bool = false
    private var isLiveStreamMode: Bool = false
    private var isAtLiveEdge: Bool = true
    private var totalDuration: TimeInterval = 0
    private var hudHideTimer: Timer?
    private var isHudVisible: Bool = true

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isHidden = true
        alpha = 0.0
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        hudHideTimer?.invalidate()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = videoSurfaceView.bounds
        topGradientLayer.frame = CGRect(x: 0, y: 0, width: hudContainer.bounds.width, height: 108)
        bottomGradientLayer.frame = CGRect(
            x: 0,
            y: max(0, hudContainer.bounds.height - 110),
            width: hudContainer.bounds.width,
            height: 110
        )
        CATransaction.commit()
    }

    private func setupUI() {
        videoSurfaceView.backgroundColor = .black
        videoSurfaceView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(videoSurfaceView)

        playerLayer.videoGravity = .resizeAspect
        playerLayer.backgroundColor = UIColor.black.cgColor
        videoSurfaceView.layer.addSublayer(playerLayer)

        let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap))
        singleTap.numberOfTapsRequired = 1
        singleTap.delegate = self
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = self
        singleTap.require(toFail: doubleTap)
        videoSurfaceView.addGestureRecognizer(singleTap)
        videoSurfaceView.addGestureRecognizer(doubleTap)

        hudContainer.backgroundColor = UIColor.black.withAlphaComponent(0.28)
        hudContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hudContainer)

        let hudTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap))
        hudTap.cancelsTouchesInView = false
        hudTap.delegate = self
        hudTap.require(toFail: doubleTap)
        hudContainer.addGestureRecognizer(hudTap)
        let hudDoubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        hudDoubleTap.numberOfTapsRequired = 2
        hudDoubleTap.delegate = self
        hudContainer.addGestureRecognizer(hudDoubleTap)

        topGradientLayer.colors = [
            UIColor.black.withAlphaComponent(0.75).cgColor,
            UIColor.clear.cgColor
        ]
        hudContainer.layer.addSublayer(topGradientLayer)

        bottomGradientLayer.colors = [
            UIColor.clear.cgColor,
            UIColor.black.withAlphaComponent(0.82).cgColor
        ]
        hudContainer.layer.addSublayer(bottomGradientLayer)

        titleLabel.font = UIFont.systemFont(ofSize: 15, weight: .bold)
        titleLabel.textColor = .white
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        hudContainer.addSubview(titleLabel)

        channelLabel.font = UIFont.systemFont(ofSize: 12, weight: .medium)
        channelLabel.textColor = UIColor(white: 0.82, alpha: 1.0)
        channelLabel.lineBreakMode = .byTruncatingTail
        channelLabel.translatesAutoresizingMaskIntoConstraints = false
        hudContainer.addSubview(channelLabel)

        prevTrackButton.setImage(makeSkipIcon(forward: false, size: CGSize(width: 24, height: 24)), for: .normal)
        prevTrackButton.tintColor = .white
        prevTrackButton.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        prevTrackButton.layer.cornerRadius = 21
        prevTrackButton.addTarget(self, action: #selector(didTapPrevTrack), for: .touchUpInside)
        prevTrackButton.translatesAutoresizingMaskIntoConstraints = false
        hudContainer.addSubview(prevTrackButton)

        rewind10Button.setImage(makeJump10Icon(forward: false, size: CGSize(width: 28, height: 28)), for: .normal)
        rewind10Button.tintColor = .white
        rewind10Button.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        rewind10Button.layer.cornerRadius = 24
        rewind10Button.addTarget(self, action: #selector(didTapRewind10), for: .touchUpInside)
        rewind10Button.translatesAutoresizingMaskIntoConstraints = false
        hudContainer.addSubview(rewind10Button)

        playPauseButton.setImage(makePauseGlyph(size: CGSize(width: 26, height: 26)), for: .normal)
        playPauseButton.tintColor = .white
        playPauseButton.backgroundColor = UIColor.black.withAlphaComponent(0.56)
        playPauseButton.layer.cornerRadius = 31
        playPauseButton.addTarget(self, action: #selector(didTapPlayPause), for: .touchUpInside)
        playPauseButton.translatesAutoresizingMaskIntoConstraints = false
        hudContainer.addSubview(playPauseButton)

        forward10Button.setImage(makeJump10Icon(forward: true, size: CGSize(width: 28, height: 28)), for: .normal)
        forward10Button.tintColor = .white
        forward10Button.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        forward10Button.layer.cornerRadius = 24
        forward10Button.addTarget(self, action: #selector(didTapForward10), for: .touchUpInside)
        forward10Button.translatesAutoresizingMaskIntoConstraints = false
        hudContainer.addSubview(forward10Button)

        nextTrackButton.setImage(makeSkipIcon(forward: true, size: CGSize(width: 24, height: 24)), for: .normal)
        nextTrackButton.tintColor = .white
        nextTrackButton.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        nextTrackButton.layer.cornerRadius = 21
        nextTrackButton.addTarget(self, action: #selector(didTapNextTrack), for: .touchUpInside)
        nextTrackButton.translatesAutoresizingMaskIntoConstraints = false
        hudContainer.addSubview(nextTrackButton)

        timeLabel.text = "0:00 / 0:00"
        timeLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        timeLabel.textColor = .white
        timeLabel.translatesAutoresizingMaskIntoConstraints = false
        hudContainer.addSubview(timeLabel)

        liveControl.isHidden = true
        liveControl.addTarget(self, action: #selector(didTapLiveStatus), for: .touchUpInside)
        liveControl.translatesAutoresizingMaskIntoConstraints = false
        hudContainer.addSubview(liveControl)

        liveStack.axis = .horizontal
        liveStack.alignment = .center
        liveStack.spacing = 5
        liveStack.isUserInteractionEnabled = false
        liveStack.translatesAutoresizingMaskIntoConstraints = false
        liveControl.addSubview(liveStack)

        liveLagLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
        liveLagLabel.textColor = .white
        liveLagLabel.isHidden = true
        liveStack.addArrangedSubview(liveLagLabel)

        liveDotView.backgroundColor = UIColor(red: 0.90, green: 0.08, blue: 0.16, alpha: 1.0)
        liveDotView.layer.cornerRadius = 3.5
        liveDotView.translatesAutoresizingMaskIntoConstraints = false
        liveDotView.widthAnchor.constraint(equalToConstant: 7).isActive = true
        liveDotView.heightAnchor.constraint(equalToConstant: 7).isActive = true
        liveStack.addArrangedSubview(liveDotView)

        liveTextLabel.text = "Live"
        liveTextLabel.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        liveTextLabel.textColor = .white
        liveStack.addArrangedSubview(liveTextLabel)

        applyLiveStatusAppearance(behindLiveSeconds: 0)

        progressSlider.minimumValue = 0.0
        progressSlider.maximumValue = 1.0
        progressSlider.minimumTrackTintColor = UIColor(red: 0.94, green: 0.16, blue: 0.16, alpha: 1.0)
        progressSlider.maximumTrackTintColor = UIColor.white.withAlphaComponent(0.32)
        progressSlider.setThumbImage(makeSliderThumb(diameter: 14), for: .normal)
        progressSlider.addTarget(self, action: #selector(sliderTouchDown), for: .touchDown)
        progressSlider.addTarget(self, action: #selector(sliderValueChanged), for: .valueChanged)
        progressSlider.addTarget(self, action: #selector(sliderTouchUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        progressSlider.translatesAutoresizingMaskIntoConstraints = false
        hudContainer.addSubview(progressSlider)

        collapseButton.setImage(makeExitFullscreenIcon(size: CGSize(width: 20, height: 20)), for: .normal)
        collapseButton.tintColor = .white
        collapseButton.backgroundColor = UIColor.white.withAlphaComponent(0.14)
        collapseButton.layer.cornerRadius = 17
        collapseButton.addTarget(self, action: #selector(didTapExit), for: .touchUpInside)
        collapseButton.translatesAutoresizingMaskIntoConstraints = false
        hudContainer.addSubview(collapseButton)

        doubleTapFeedbackLabel.font = UIFont.systemFont(ofSize: 14, weight: .bold)
        doubleTapFeedbackLabel.textColor = .white
        doubleTapFeedbackLabel.textAlignment = .center
        doubleTapFeedbackLabel.backgroundColor = UIColor.black.withAlphaComponent(0.60)
        doubleTapFeedbackLabel.layer.cornerRadius = 16
        doubleTapFeedbackLabel.clipsToBounds = true
        doubleTapFeedbackLabel.alpha = 0.0
        doubleTapFeedbackLabel.isUserInteractionEnabled = false
        doubleTapFeedbackLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(doubleTapFeedbackLabel)

        loadingSpinner.hidesWhenStopped = true
        loadingSpinner.color = .white
        loadingSpinner.isHidden = true
        loadingSpinner.translatesAutoresizingMaskIntoConstraints = false
        addSubview(loadingSpinner)

        let safe = safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            videoSurfaceView.topAnchor.constraint(equalTo: topAnchor),
            videoSurfaceView.bottomAnchor.constraint(equalTo: bottomAnchor),
            videoSurfaceView.leadingAnchor.constraint(equalTo: leadingAnchor),
            videoSurfaceView.trailingAnchor.constraint(equalTo: trailingAnchor),

            hudContainer.topAnchor.constraint(equalTo: topAnchor),
            hudContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
            hudContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            hudContainer.trailingAnchor.constraint(equalTo: trailingAnchor),

            titleLabel.topAnchor.constraint(equalTo: safe.topAnchor, constant: 12),
            titleLabel.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -16),

            channelLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            channelLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            channelLabel.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -16),

            playPauseButton.centerXAnchor.constraint(equalTo: hudContainer.centerXAnchor),
            playPauseButton.centerYAnchor.constraint(equalTo: hudContainer.centerYAnchor),
            playPauseButton.widthAnchor.constraint(equalToConstant: 62),
            playPauseButton.heightAnchor.constraint(equalToConstant: 62),

            rewind10Button.centerYAnchor.constraint(equalTo: playPauseButton.centerYAnchor),
            rewind10Button.trailingAnchor.constraint(equalTo: playPauseButton.leadingAnchor, constant: -24),
            rewind10Button.widthAnchor.constraint(equalToConstant: 48),
            rewind10Button.heightAnchor.constraint(equalToConstant: 48),

            prevTrackButton.centerYAnchor.constraint(equalTo: playPauseButton.centerYAnchor),
            prevTrackButton.trailingAnchor.constraint(equalTo: rewind10Button.leadingAnchor, constant: -18),
            prevTrackButton.widthAnchor.constraint(equalToConstant: 42),
            prevTrackButton.heightAnchor.constraint(equalToConstant: 42),

            forward10Button.centerYAnchor.constraint(equalTo: playPauseButton.centerYAnchor),
            forward10Button.leadingAnchor.constraint(equalTo: playPauseButton.trailingAnchor, constant: 24),
            forward10Button.widthAnchor.constraint(equalToConstant: 48),
            forward10Button.heightAnchor.constraint(equalToConstant: 48),

            nextTrackButton.centerYAnchor.constraint(equalTo: playPauseButton.centerYAnchor),
            nextTrackButton.leadingAnchor.constraint(equalTo: forward10Button.trailingAnchor, constant: 18),
            nextTrackButton.widthAnchor.constraint(equalToConstant: 42),
            nextTrackButton.heightAnchor.constraint(equalToConstant: 42),

            timeLabel.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            timeLabel.bottomAnchor.constraint(equalTo: progressSlider.topAnchor, constant: -4),

            liveControl.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            liveControl.bottomAnchor.constraint(equalTo: progressSlider.topAnchor, constant: -2),

            liveStack.topAnchor.constraint(equalTo: liveControl.topAnchor, constant: 4),
            liveStack.bottomAnchor.constraint(equalTo: liveControl.bottomAnchor, constant: -4),
            liveStack.leadingAnchor.constraint(equalTo: liveControl.leadingAnchor),
            liveStack.trailingAnchor.constraint(equalTo: liveControl.trailingAnchor, constant: -12),

            collapseButton.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -14),
            collapseButton.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -12),
            collapseButton.widthAnchor.constraint(equalToConstant: 34),
            collapseButton.heightAnchor.constraint(equalToConstant: 34),

            progressSlider.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            progressSlider.trailingAnchor.constraint(equalTo: collapseButton.leadingAnchor, constant: -14),
            progressSlider.centerYAnchor.constraint(equalTo: collapseButton.centerYAnchor),

            doubleTapFeedbackLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            doubleTapFeedbackLabel.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -70),
            doubleTapFeedbackLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 88),
            doubleTapFeedbackLabel.heightAnchor.constraint(equalToConstant: 32),

            loadingSpinner.centerXAnchor.constraint(equalTo: centerXAnchor),
            loadingSpinner.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    func present(
        title: String,
        channel: String,
        isPlaying: Bool,
        isLive: Bool = false
    ) {
        titleLabel.text = title
        channelLabel.text = channel
        isLiveStreamMode = isLive
        if isLive {
            isAtLiveEdge = true
            timeLabel.isHidden = true
            liveControl.isHidden = false
            progressSlider.value = 1.0
            applyLiveStatusAppearance(behindLiveSeconds: 0)
        } else {
            timeLabel.isHidden = false
            liveControl.isHidden = true
        }
        updatePlayState(isPlaying: isPlaying)

        isHidden = false
        setHudVisible(true, animated: false)
        scheduleHudAutoHide()
    }

    func dismissOverlay(clearPlayer: Bool = true) {
        hudHideTimer?.invalidate()
        hudHideTimer = nil
        setBuffering(false)
        if clearPlayer {
            playerLayer.player = nil
        }
        isHidden = true
        alpha = 0.0
    }

    func setBuffering(_ buffering: Bool) {
        if buffering {
            playPauseButton.isHidden = true
            loadingSpinner.isHidden = false
            loadingSpinner.startAnimating()
        } else {
            loadingSpinner.stopAnimating()
            loadingSpinner.isHidden = true
            playPauseButton.isHidden = false
        }
    }

    func updateMetadata(title: String, channel: String) {
        titleLabel.text = title
        channelLabel.text = channel
    }

    func updatePlayState(isPlaying: Bool) {
        isCurrentlyPlaying = isPlaying
        let img = isPlaying
            ? makePauseGlyph(size: CGSize(width: 26, height: 26))
            : makePlayGlyph(size: CGSize(width: 26, height: 26))
        playPauseButton.setImage(img, for: .normal)
        if isPlaying {
            scheduleHudAutoHide()
        } else {
            hudHideTimer?.invalidate()
            setHudVisible(true, animated: true)
        }
    }

    func updateProgress(elapsed: TimeInterval, duration: TimeInterval) {
        isLiveStreamMode = false
        timeLabel.isHidden = false
        liveControl.isHidden = true
        guard !isScrubbing else { return }
        totalDuration = max(0, duration)
        let safeElapsed = max(0, elapsed)
        let frac = totalDuration > 0 ? Float(min(max(safeElapsed / totalDuration, 0.0), 1.0)) : 0.0
        progressSlider.value = frac
        timeLabel.text = "\(formatClock(safeElapsed)) / \(totalDuration > 0 ? formatClock(totalDuration) : "--:--")"
    }

    func updateLiveProgress(fraction: Double, isAtLiveEdge: Bool, behindLiveSeconds: TimeInterval = 0) {
        isLiveStreamMode = true
        timeLabel.isHidden = true
        liveControl.isHidden = false
        guard !isScrubbing else { return }
        self.isAtLiveEdge = isAtLiveEdge
        applyLiveStatusAppearance(behindLiveSeconds: isAtLiveEdge ? 0 : behindLiveSeconds)
        let clamped = Float(min(max(fraction, 0.0), 1.0))
        progressSlider.value = isAtLiveEdge ? 1.0 : clamped
    }

    func previewLiveScrub(isAtLiveEdge: Bool, behindLiveSeconds: TimeInterval) {
        isLiveStreamMode = true
        timeLabel.isHidden = true
        liveControl.isHidden = false
        self.isAtLiveEdge = isAtLiveEdge
        applyLiveStatusAppearance(behindLiveSeconds: isAtLiveEdge ? 0 : behindLiveSeconds)
    }

    private func applyLiveStatusAppearance(behindLiveSeconds: TimeInterval) {
        if isAtLiveEdge {
            liveLagLabel.isHidden = true
            liveLagLabel.text = nil
            liveDotView.backgroundColor = UIColor(red: 0.90, green: 0.08, blue: 0.16, alpha: 1.0)
        } else {
            let lag = max(1, Int(behindLiveSeconds.rounded()))
            liveLagLabel.text = "-\(formatClock(TimeInterval(lag)))"
            liveLagLabel.isHidden = false
            liveDotView.backgroundColor = .white
        }
        liveTextLabel.text = "Live"
        liveTextLabel.textColor = .white
    }

    // MARK: - HUD & Gestures
    private func setHudVisible(_ visible: Bool, animated: Bool) {
        isHudVisible = visible
        let apply = {
            self.hudContainer.alpha = visible ? 1.0 : 0.0
        }
        if animated {
            UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: apply)
        } else {
            apply()
        }
    }

    private func scheduleHudAutoHide() {
        hudHideTimer?.invalidate()
        guard isCurrentlyPlaying else { return }
        hudHideTimer = Timer.scheduledTimer(withTimeInterval: 3.8, repeats: false) { [weak self] _ in
            guard let self = self, self.isCurrentlyPlaying else { return }
            self.setHudVisible(false, animated: true)
        }
    }

    @objc private func handleSingleTap() {
        let nextVisible = !isHudVisible
        setHudVisible(nextVisible, animated: true)
        if nextVisible {
            scheduleHudAutoHide()
        } else {
            hudHideTimer?.invalidate()
        }
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        let x = gesture.location(in: self).x
        let forward = x >= bounds.width * 0.5
        let delta: Double = forward ? 10.0 : -10.0
        onSeekBySeconds?(delta)
        showDoubleTapFeedback(forward ? "+10 sec  »" : "«  -10 sec")
        if isHudVisible {
            scheduleHudAutoHide()
        }
    }

    private func showDoubleTapFeedback(_ text: String) {
        doubleTapFeedbackLabel.text = "  \(text)  "
        doubleTapFeedbackLabel.alpha = 1.0
        doubleTapFeedbackLabel.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
        UIView.animate(withDuration: 0.16) {
            self.doubleTapFeedbackLabel.transform = .identity
        }
        UIView.animate(withDuration: 0.25, delay: 0.55, options: [.beginFromCurrentState]) {
            self.doubleTapFeedbackLabel.alpha = 0.0
        }
    }

    // MARK: - UIGestureRecognizerDelegate
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var current: UIView? = touch.view
        while let view = current {
            if view is UIControl {
                return false
            }
            current = view.superview
        }
        return true
    }

    // MARK: - Actions
    @objc private func didTapExit() {
        onExitFullscreen?()
    }

    @objc private func didTapPlayPause() {
        onTogglePlayPause?()
        scheduleHudAutoHide()
    }

    @objc private func didTapRewind10() {
        onSeekBySeconds?(-10.0)
        scheduleHudAutoHide()
    }

    @objc private func didTapForward10() {
        onSeekBySeconds?(10.0)
        scheduleHudAutoHide()
    }

    @objc private func didTapPrevTrack() {
        onPreviousTrack?()
        scheduleHudAutoHide()
    }

    @objc private func didTapNextTrack() {
        onNextTrack?()
        scheduleHudAutoHide()
    }

    @objc private func sliderTouchDown() {
        isScrubbing = true
        hudHideTimer?.invalidate()
    }

    @objc private func didTapLiveStatus() {
        isAtLiveEdge = true
        applyLiveStatusAppearance(behindLiveSeconds: 0)
        progressSlider.value = 1.0
        onJumpToLive?()
        scheduleHudAutoHide()
    }

    @objc private func sliderValueChanged() {
        if isLiveStreamMode {
            let frac = Double(progressSlider.value)
            let edge = frac >= 0.985
            isAtLiveEdge = edge
            if edge {
                applyLiveStatusAppearance(behindLiveSeconds: 0)
            }
            onSeekToFraction?(frac, false)
            return
        }
        let previewSec = Double(progressSlider.value) * totalDuration
        timeLabel.text = "\(formatClock(previewSec)) / \(totalDuration > 0 ? formatClock(totalDuration) : "--:--")"
        onSeekToFraction?(Double(progressSlider.value), false)
    }

    @objc private func sliderTouchUp() {
        isScrubbing = false
        onSeekToFraction?(Double(progressSlider.value), true)
        scheduleHudAutoHide()
    }

    private func formatClock(_ sec: TimeInterval) -> String {
        let total = max(0, Int(sec.rounded(.down)))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    // MARK: - CoreGraphics Vector Icons (iOS 12+ compatible)
    private func makePlayGlyph(size: CGSize) -> UIImage? {
        UIGraphicsBeginImageContextWithOptions(size, false, 0)
        defer { UIGraphicsEndImageContext() }
        guard let ctx = UIGraphicsGetCurrentContext() else { return nil }
        ctx.setFillColor(UIColor.white.cgColor)
        let p = UIBezierPath()
        p.move(to: CGPoint(x: size.width * 0.28, y: size.height * 0.16))
        p.addLine(to: CGPoint(x: size.width * 0.84, y: size.height * 0.50))
        p.addLine(to: CGPoint(x: size.width * 0.28, y: size.height * 0.84))
        p.close()
        ctx.addPath(p.cgPath)
        ctx.fillPath()
        return UIGraphicsGetImageFromCurrentImageContext()?.withRenderingMode(.alwaysTemplate)
    }

    private func makePauseGlyph(size: CGSize) -> UIImage? {
        UIGraphicsBeginImageContextWithOptions(size, false, 0)
        defer { UIGraphicsEndImageContext() }
        guard let ctx = UIGraphicsGetCurrentContext() else { return nil }
        ctx.setFillColor(UIColor.white.cgColor)
        let barW = size.width * 0.22
        let barH = size.height * 0.64
        let y = size.height * 0.18
        ctx.fill(CGRect(x: size.width * 0.22, y: y, width: barW, height: barH))
        ctx.fill(CGRect(x: size.width * 0.56, y: y, width: barW, height: barH))
        return UIGraphicsGetImageFromCurrentImageContext()?.withRenderingMode(.alwaysTemplate)
    }

    private func makeSkipIcon(forward: Bool, size: CGSize) -> UIImage? {
        UIGraphicsBeginImageContextWithOptions(size, false, 0)
        defer { UIGraphicsEndImageContext() }
        guard let ctx = UIGraphicsGetCurrentContext() else { return nil }
        ctx.setFillColor(UIColor.white.cgColor)
        if forward {
            let p = UIBezierPath()
            p.move(to: CGPoint(x: size.width * 0.18, y: size.height * 0.24))
            p.addLine(to: CGPoint(x: size.width * 0.66, y: size.height * 0.50))
            p.addLine(to: CGPoint(x: size.width * 0.18, y: size.height * 0.76))
            p.close()
            ctx.addPath(p.cgPath)
            ctx.fillPath()
            ctx.fill(CGRect(x: size.width * 0.72, y: size.height * 0.24, width: size.width * 0.12, height: size.height * 0.52))
        } else {
            ctx.fill(CGRect(x: size.width * 0.16, y: size.height * 0.24, width: size.width * 0.12, height: size.height * 0.52))
            let p = UIBezierPath()
            p.move(to: CGPoint(x: size.width * 0.82, y: size.height * 0.24))
            p.addLine(to: CGPoint(x: size.width * 0.34, y: size.height * 0.50))
            p.addLine(to: CGPoint(x: size.width * 0.82, y: size.height * 0.76))
            p.close()
            ctx.addPath(p.cgPath)
            ctx.fillPath()
        }
        return UIGraphicsGetImageFromCurrentImageContext()?.withRenderingMode(.alwaysTemplate)
    }

    private func makeJump10Icon(forward: Bool, size: CGSize) -> UIImage? {
        UIGraphicsBeginImageContextWithOptions(size, false, 0)
        defer { UIGraphicsEndImageContext() }
        guard let ctx = UIGraphicsGetCurrentContext() else { return nil }
        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setLineWidth(2.0)
        ctx.setLineCap(.round)
        let center = CGPoint(x: size.width * 0.5, y: size.height * 0.54)
        let radius = size.width * 0.34
        let startAngle: CGFloat = forward ? -CGFloat.pi * 0.48 : -CGFloat.pi * 0.52
        let endAngle: CGFloat = forward ? CGFloat.pi * 1.15 : CGFloat.pi * 0.85
        ctx.addArc(center: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: !forward)
        ctx.strokePath()

        let text = "10" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .bold),
            .foregroundColor: UIColor.white
        ]
        let tSize = text.size(withAttributes: attrs)
        text.draw(at: CGPoint(x: center.x - tSize.width * 0.5, y: center.y - tSize.height * 0.5), withAttributes: attrs)
        return UIGraphicsGetImageFromCurrentImageContext()?.withRenderingMode(.alwaysTemplate)
    }

    private func makeExitFullscreenIcon(size: CGSize) -> UIImage? {
        UIGraphicsBeginImageContextWithOptions(size, false, 0)
        defer { UIGraphicsEndImageContext() }
        guard let ctx = UIGraphicsGetCurrentContext() else { return nil }
        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setLineWidth(1.8)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        // Top-left inward corner
        ctx.move(to: CGPoint(x: size.width * 0.18, y: size.height * 0.38))
        ctx.addLine(to: CGPoint(x: size.width * 0.38, y: size.height * 0.38))
        ctx.addLine(to: CGPoint(x: size.width * 0.38, y: size.height * 0.18))
        // Bottom-right inward corner
        ctx.move(to: CGPoint(x: size.width * 0.82, y: size.height * 0.62))
        ctx.addLine(to: CGPoint(x: size.width * 0.62, y: size.height * 0.62))
        ctx.addLine(to: CGPoint(x: size.width * 0.62, y: size.height * 0.82))
        ctx.strokePath()
        return UIGraphicsGetImageFromCurrentImageContext()?.withRenderingMode(.alwaysTemplate)
    }

    private func makeSliderThumb(diameter: CGFloat) -> UIImage? {
        let size = CGSize(width: diameter, height: diameter)
        UIGraphicsBeginImageContextWithOptions(size, false, 0)
        defer { UIGraphicsEndImageContext() }
        guard let ctx = UIGraphicsGetCurrentContext() else { return nil }
        ctx.setFillColor(UIColor(red: 0.96, green: 0.18, blue: 0.18, alpha: 1.0).cgColor)
        ctx.fillEllipse(in: CGRect(origin: .zero, size: size))
        return UIGraphicsGetImageFromCurrentImageContext()
    }
}
