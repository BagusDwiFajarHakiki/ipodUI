import UIKit
import AVFoundation

final class IPodVideoPlayerOverlayView: UIView {
    var onExitFullscreen: (() -> Void)?
    var onTogglePlayPause: (() -> Void)?
    var onSeekBySeconds: ((Double) -> Void)?
    var onSeekToFraction: ((Double, Bool) -> Void)?
    var onNextTrack: (() -> Void)?
    var onPreviousTrack: (() -> Void)?
    var onSelectQuality: ((IPodVideoQualityOption) -> Void)?
    var onRequestAudioOnly: (() -> Void)?

    private let videoSurfaceView = UIView()
    let playerLayer = AVPlayerLayer()

    private let hudContainer = UIView()
    private let topGradientLayer = CAGradientLayer()
    private let bottomGradientLayer = CAGradientLayer()

    private let backButton = UIButton(type: .custom)
    private let titleLabel = UILabel()
    private let channelLabel = UILabel()
    private let audioOnlyButton = UIButton(type: .custom)
    private let qualityButton = UIButton(type: .custom)

    private let prevTrackButton = UIButton(type: .custom)
    private let rewind10Button = UIButton(type: .custom)
    private let playPauseButton = UIButton(type: .custom)
    private let forward10Button = UIButton(type: .custom)
    private let nextTrackButton = UIButton(type: .custom)

    private let timeLabel = UILabel()
    private let progressSlider = UISlider()
    private let collapseButton = UIButton(type: .custom)

    private let doubleTapFeedbackLabel = UILabel()

    // Resolution picker sheet
    private let qualityBackdrop = UIView()
    private let qualitySheet = UIView()
    private let qualityHeaderLabel = UILabel()
    private let qualityStackView = UIStackView()

    private var qualityOptions: [IPodVideoQualityOption] = []
    private var activeQuality: IPodVideoQualityOption?
    private var isCurrentlyPlaying: Bool = false
    private var isScrubbing: Bool = false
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
        playerLayer.frame = videoSurfaceView.bounds
        topGradientLayer.frame = CGRect(x: 0, y: 0, width: hudContainer.bounds.width, height: 108)
        bottomGradientLayer.frame = CGRect(
            x: 0,
            y: max(0, hudContainer.bounds.height - 110),
            width: hudContainer.bounds.width,
            height: 110
        )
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
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        singleTap.require(toFail: doubleTap)
        videoSurfaceView.addGestureRecognizer(singleTap)
        videoSurfaceView.addGestureRecognizer(doubleTap)

        hudContainer.backgroundColor = UIColor.black.withAlphaComponent(0.28)
        hudContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hudContainer)

        let hudTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap))
        hudTap.cancelsTouchesInView = false
        hudTap.require(toFail: doubleTap)
        hudContainer.addGestureRecognizer(hudTap)
        let hudDoubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        hudDoubleTap.numberOfTapsRequired = 2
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

        backButton.setImage(makeChevronDownIcon(size: CGSize(width: 22, height: 22)), for: .normal)
        backButton.tintColor = .white
        backButton.backgroundColor = UIColor.white.withAlphaComponent(0.14)
        backButton.layer.cornerRadius = 18
        backButton.addTarget(self, action: #selector(didTapExit), for: .touchUpInside)
        backButton.translatesAutoresizingMaskIntoConstraints = false
        hudContainer.addSubview(backButton)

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

        audioOnlyButton.setImage(makeHeadphonesIcon(size: CGSize(width: 15, height: 15)), for: .normal)
        audioOnlyButton.setTitle(" Audio", for: .normal)
        audioOnlyButton.titleLabel?.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        audioOnlyButton.tintColor = .white
        audioOnlyButton.setTitleColor(.white, for: .normal)
        audioOnlyButton.backgroundColor = UIColor.white.withAlphaComponent(0.16)
        audioOnlyButton.layer.cornerRadius = 14
        audioOnlyButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 10, bottom: 6, right: 11)
        audioOnlyButton.addTarget(self, action: #selector(didTapAudioOnly), for: .touchUpInside)
        audioOnlyButton.translatesAutoresizingMaskIntoConstraints = false
        hudContainer.addSubview(audioOnlyButton)

        qualityButton.setImage(makeSettingsGearIcon(size: CGSize(width: 15, height: 15)), for: .normal)
        qualityButton.setTitle(" 480p", for: .normal)
        qualityButton.titleLabel?.font = UIFont.systemFont(ofSize: 12, weight: .bold)
        qualityButton.tintColor = .white
        qualityButton.setTitleColor(.white, for: .normal)
        qualityButton.backgroundColor = UIColor.white.withAlphaComponent(0.18)
        qualityButton.layer.cornerRadius = 14
        qualityButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 10, bottom: 6, right: 11)
        qualityButton.addTarget(self, action: #selector(didTapQuality), for: .touchUpInside)
        qualityButton.translatesAutoresizingMaskIntoConstraints = false
        hudContainer.addSubview(qualityButton)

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

        // Quality Selector Sheet
        qualityBackdrop.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        qualityBackdrop.isHidden = true
        qualityBackdrop.alpha = 0.0
        qualityBackdrop.translatesAutoresizingMaskIntoConstraints = false
        addSubview(qualityBackdrop)
        let dismissSheetTap = UITapGestureRecognizer(target: self, action: #selector(dismissQualitySheet))
        qualityBackdrop.addGestureRecognizer(dismissSheetTap)

        qualitySheet.backgroundColor = UIColor(white: 0.12, alpha: 0.96)
        qualitySheet.layer.cornerRadius = 14
        qualitySheet.layer.borderWidth = 0.8
        qualitySheet.layer.borderColor = UIColor.white.withAlphaComponent(0.16).cgColor
        qualitySheet.clipsToBounds = true
        qualitySheet.translatesAutoresizingMaskIntoConstraints = false
        qualityBackdrop.addSubview(qualitySheet)

        qualityHeaderLabel.text = "Resolusi Video"
        qualityHeaderLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .bold)
        qualityHeaderLabel.textColor = UIColor(white: 0.92, alpha: 1.0)
        qualityHeaderLabel.textAlignment = .center
        qualityHeaderLabel.translatesAutoresizingMaskIntoConstraints = false
        qualitySheet.addSubview(qualityHeaderLabel)

        qualityStackView.axis = .vertical
        qualityStackView.spacing = 4
        qualityStackView.translatesAutoresizingMaskIntoConstraints = false
        qualitySheet.addSubview(qualityStackView)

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

            backButton.topAnchor.constraint(equalTo: safe.topAnchor, constant: 12),
            backButton.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 14),
            backButton.widthAnchor.constraint(equalToConstant: 36),
            backButton.heightAnchor.constraint(equalToConstant: 36),

            titleLabel.topAnchor.constraint(equalTo: backButton.topAnchor, constant: -1),
            titleLabel.leadingAnchor.constraint(equalTo: backButton.trailingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: audioOnlyButton.leadingAnchor, constant: -12),

            channelLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            channelLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            channelLabel.trailingAnchor.constraint(lessThanOrEqualTo: audioOnlyButton.leadingAnchor, constant: -12),

            qualityButton.centerYAnchor.constraint(equalTo: backButton.centerYAnchor),
            qualityButton.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -14),

            audioOnlyButton.centerYAnchor.constraint(equalTo: backButton.centerYAnchor),
            audioOnlyButton.trailingAnchor.constraint(equalTo: qualityButton.leadingAnchor, constant: -8),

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

            qualityBackdrop.topAnchor.constraint(equalTo: topAnchor),
            qualityBackdrop.bottomAnchor.constraint(equalTo: bottomAnchor),
            qualityBackdrop.leadingAnchor.constraint(equalTo: leadingAnchor),
            qualityBackdrop.trailingAnchor.constraint(equalTo: trailingAnchor),

            qualitySheet.centerXAnchor.constraint(equalTo: qualityBackdrop.centerXAnchor),
            qualitySheet.centerYAnchor.constraint(equalTo: qualityBackdrop.centerYAnchor),
            qualitySheet.widthAnchor.constraint(equalToConstant: 248),

            qualityHeaderLabel.topAnchor.constraint(equalTo: qualitySheet.topAnchor, constant: 12),
            qualityHeaderLabel.leadingAnchor.constraint(equalTo: qualitySheet.leadingAnchor, constant: 12),
            qualityHeaderLabel.trailingAnchor.constraint(equalTo: qualitySheet.trailingAnchor, constant: -12),

            qualityStackView.topAnchor.constraint(equalTo: qualityHeaderLabel.bottomAnchor, constant: 10),
            qualityStackView.leadingAnchor.constraint(equalTo: qualitySheet.leadingAnchor, constant: 10),
            qualityStackView.trailingAnchor.constraint(equalTo: qualitySheet.trailingAnchor, constant: -10),
            qualityStackView.bottomAnchor.constraint(equalTo: qualitySheet.bottomAnchor, constant: -12)
        ])
    }

    func present(
        title: String,
        channel: String,
        qualities: [IPodVideoQualityOption],
        activeQuality: IPodVideoQualityOption?,
        isPlaying: Bool
    ) {
        titleLabel.text = title
        channelLabel.text = channel
        updateQualities(qualities, activeQuality: activeQuality)
        updatePlayState(isPlaying: isPlaying)

        qualityBackdrop.isHidden = true
        qualityBackdrop.alpha = 0.0
        isHidden = false
        setHudVisible(true, animated: false)
        UIView.animate(withDuration: 0.22) {
            self.alpha = 1.0
        }
        scheduleHudAutoHide()
    }

    func dismissOverlay() {
        hudHideTimer?.invalidate()
        hudHideTimer = nil
        qualityBackdrop.isHidden = true
        qualityBackdrop.alpha = 0.0
        playerLayer.player = nil
        isHidden = true
        alpha = 0.0
    }

    func updateMetadata(title: String, channel: String) {
        titleLabel.text = title
        channelLabel.text = channel
    }

    func updateQualities(_ options: [IPodVideoQualityOption], activeQuality: IPodVideoQualityOption?) {
        self.qualityOptions = options
        self.activeQuality = activeQuality ?? options.first
        let label = self.activeQuality?.label ?? "Auto"
        qualityButton.setTitle(" \(label)", for: .normal)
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
        guard !isScrubbing else { return }
        totalDuration = max(0, duration)
        let safeElapsed = max(0, elapsed)
        let frac = totalDuration > 0 ? Float(min(max(safeElapsed / totalDuration, 0.0), 1.0)) : 0.0
        progressSlider.value = frac
        timeLabel.text = "\(formatClock(safeElapsed)) / \(totalDuration > 0 ? formatClock(totalDuration) : "--:--")"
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
        guard isCurrentlyPlaying, qualityBackdrop.isHidden else { return }
        hudHideTimer = Timer.scheduledTimer(withTimeInterval: 3.8, repeats: false) { [weak self] _ in
            guard let self = self, self.isCurrentlyPlaying, self.qualityBackdrop.isHidden else { return }
            self.setHudVisible(false, animated: true)
        }
    }

    @objc private func handleSingleTap() {
        if !qualityBackdrop.isHidden {
            dismissQualitySheet()
            return
        }
        let nextVisible = !isHudVisible
        setHudVisible(nextVisible, animated: true)
        if nextVisible {
            scheduleHudAutoHide()
        } else {
            hudHideTimer?.invalidate()
        }
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        guard qualityBackdrop.isHidden else { return }
        let x = gesture.location(in: self).x
        let forward = x >= bounds.width * 0.5
        let delta: Double = forward ? 10.0 : -10.0
        onSeekBySeconds?(delta)
        showDoubleTapFeedback(forward ? "+10 detik  »" : "«  -10 detik")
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

    // MARK: - Actions
    @objc private func didTapExit() {
        onExitFullscreen?()
    }

    @objc private func didTapAudioOnly() {
        onRequestAudioOnly?()
    }

    @objc private func didTapPlayPause() {
        onTogglePlayPause?()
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

    @objc private func didTapQuality() {
        hudHideTimer?.invalidate()
        rebuildQualityRows()
        qualityBackdrop.isHidden = false
        qualitySheet.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
        UIView.animate(withDuration: 0.20, delay: 0, options: [.curveEaseOut]) {
            self.qualityBackdrop.alpha = 1.0
            self.qualitySheet.transform = .identity
        }
    }

    @objc private func dismissQualitySheet() {
        UIView.animate(withDuration: 0.16, animations: {
            self.qualityBackdrop.alpha = 0.0
        }, completion: { _ in
            self.qualityBackdrop.isHidden = true
            self.scheduleHudAutoHide()
        })
    }

    private func rebuildQualityRows() {
        for v in qualityStackView.arrangedSubviews {
            qualityStackView.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        for (idx, option) in qualityOptions.enumerated() {
            let btn = UIButton(type: .custom)
            let isSelected = (option == activeQuality)
            let prefix = isSelected ? "✓  " : "     "
            btn.setTitle("\(prefix)\(option.label)", for: .normal)
            btn.contentHorizontalAlignment = .left
            btn.titleLabel?.font = UIFont.systemFont(ofSize: 13.5, weight: isSelected ? .bold : .medium)
            btn.setTitleColor(isSelected ? UIColor(red: 0.38, green: 0.72, blue: 1.0, alpha: 1.0) : .white, for: .normal)
            btn.backgroundColor = isSelected ? UIColor.white.withAlphaComponent(0.10) : UIColor.clear
            btn.layer.cornerRadius = 8
            btn.contentEdgeInsets = UIEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
            btn.tag = idx
            btn.addTarget(self, action: #selector(didSelectQualityRow(_:)), for: .touchUpInside)
            qualityStackView.addArrangedSubview(btn)
        }
    }

    @objc private func didSelectQualityRow(_ sender: UIButton) {
        guard qualityOptions.indices.contains(sender.tag) else { return }
        let selected = qualityOptions[sender.tag]
        updateQualities(qualityOptions, activeQuality: selected)
        dismissQualitySheet()
        onSelectQuality?(selected)
    }

    @objc private func sliderTouchDown() {
        isScrubbing = true
        hudHideTimer?.invalidate()
    }

    @objc private func sliderValueChanged() {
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
    private func makeChevronDownIcon(size: CGSize) -> UIImage? {
        UIGraphicsBeginImageContextWithOptions(size, false, 0)
        defer { UIGraphicsEndImageContext() }
        guard let ctx = UIGraphicsGetCurrentContext() else { return nil }
        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setLineWidth(2.2)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.move(to: CGPoint(x: size.width * 0.24, y: size.height * 0.36))
        ctx.addLine(to: CGPoint(x: size.width * 0.50, y: size.height * 0.66))
        ctx.addLine(to: CGPoint(x: size.width * 0.76, y: size.height * 0.36))
        ctx.strokePath()
        return UIGraphicsGetImageFromCurrentImageContext()?.withRenderingMode(.alwaysTemplate)
    }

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

    private func makeSettingsGearIcon(size: CGSize) -> UIImage? {
        UIGraphicsBeginImageContextWithOptions(size, false, 0)
        defer { UIGraphicsEndImageContext() }
        guard let ctx = UIGraphicsGetCurrentContext() else { return nil }
        let c = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setLineWidth(1.6)
        ctx.addArc(center: c, radius: size.width * 0.25, startAngle: 0, endAngle: .pi * 2, clockwise: true)
        ctx.strokePath()
        for i in 0..<8 {
            let a = CGFloat(i) * (.pi / 4.0)
            let p1 = CGPoint(x: c.x + cos(a) * size.width * 0.29, y: c.y + sin(a) * size.height * 0.29)
            let p2 = CGPoint(x: c.x + cos(a) * size.width * 0.43, y: c.y + sin(a) * size.height * 0.43)
            ctx.move(to: p1)
            ctx.addLine(to: p2)
        }
        ctx.strokePath()
        return UIGraphicsGetImageFromCurrentImageContext()?.withRenderingMode(.alwaysTemplate)
    }

    private func makeHeadphonesIcon(size: CGSize) -> UIImage? {
        UIGraphicsBeginImageContextWithOptions(size, false, 0)
        defer { UIGraphicsEndImageContext() }
        guard let ctx = UIGraphicsGetCurrentContext() else { return nil }
        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.setLineWidth(1.6)
        let c = CGPoint(x: size.width * 0.5, y: size.height * 0.55)
        ctx.addArc(center: c, radius: size.width * 0.36, startAngle: .pi, endAngle: 0, clockwise: false)
        ctx.strokePath()
        ctx.fill(CGRect(x: size.width * 0.10, y: size.height * 0.52, width: size.width * 0.16, height: size.height * 0.34))
        ctx.fill(CGRect(x: size.width * 0.74, y: size.height * 0.52, width: size.width * 0.16, height: size.height * 0.34))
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
