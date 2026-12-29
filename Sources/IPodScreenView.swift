import UIKit
import AVFoundation
import Network
import Darwin

enum IPodNowPlayingBarMode {
    case duration
    case lyrics
}

struct IPodTintPreset: Equatable {
    let id: String
    let name: String
    let color: UIColor?

    static let allPresets: [IPodTintPreset] = [
        IPodTintPreset(id: "follow_theme", name: "Follow Theme", color: nil),
        IPodTintPreset(id: "classic_blue", name: "Classic Blue", color: UIColor(red: 0.25, green: 0.52, blue: 0.92, alpha: 1.0)),
        IPodTintPreset(id: "cobalt",       name: "Cobalt",       color: UIColor(red: 0.14, green: 0.42, blue: 0.96, alpha: 1.0)),
        IPodTintPreset(id: "indigo",       name: "Indigo",       color: UIColor(red: 0.36, green: 0.34, blue: 0.88, alpha: 1.0)),
        IPodTintPreset(id: "violet",       name: "Violet",       color: UIColor(red: 0.58, green: 0.32, blue: 0.90, alpha: 1.0)),
        IPodTintPreset(id: "crimson",      name: "Crimson",      color: UIColor(red: 0.86, green: 0.22, blue: 0.28, alpha: 1.0)),
        IPodTintPreset(id: "coral",        name: "Coral",        color: UIColor(red: 0.95, green: 0.36, blue: 0.28, alpha: 1.0)),
        IPodTintPreset(id: "amber",        name: "Amber",        color: UIColor(red: 0.93, green: 0.56, blue: 0.14, alpha: 1.0)),
        IPodTintPreset(id: "gold",         name: "Gold",         color: UIColor(red: 0.88, green: 0.69, blue: 0.18, alpha: 1.0)),
        IPodTintPreset(id: "emerald",      name: "Emerald",      color: UIColor(red: 0.14, green: 0.72, blue: 0.44, alpha: 1.0)),
        IPodTintPreset(id: "mint",         name: "Mint",         color: UIColor(red: 0.16, green: 0.78, blue: 0.68, alpha: 1.0)),
        IPodTintPreset(id: "cyan",         name: "Cyan",         color: UIColor(red: 0.14, green: 0.68, blue: 0.92, alpha: 1.0)),
        IPodTintPreset(id: "rose",         name: "Rose",         color: UIColor(red: 0.90, green: 0.28, blue: 0.58, alpha: 1.0)),
        IPodTintPreset(id: "silver",       name: "Silver",       color: UIColor(red: 0.78, green: 0.81, blue: 0.86, alpha: 1.0))
    ]
}

final class IPodAppearancePreferences {
    static let shared = IPodAppearancePreferences()

    private let defaults = UserDefaults.standard
    private let tintIdKey = "ipod_tint_id"
    private let tintIsCustomKey = "ipod_tint_is_custom"
    private let tintRKey = "ipod_tint_r"
    private let tintGKey = "ipod_tint_g"
    private let tintBKey = "ipod_tint_b"
    private let tintHueKey = "ipod_tint_h"
    private let tintSatKey = "ipod_tint_s"
    private let tintBriKey = "ipod_tint_bri"
    private let clickSoundKey = "ipod_click_sound_enabled"
    private let hapticsKey = "ipod_haptics_enabled"
    private let forceSpeakerKey = "ipod_force_speaker_output"

    private(set) var tintId: String
    private(set) var customHue: CGFloat
    private(set) var customSaturation: CGFloat
    private(set) var customBrightness: CGFloat
    var isClickSoundEnabled: Bool {
        didSet {
            defaults.set(isClickSoundEnabled, forKey: clickSoundKey)
        }
    }
    var isHapticsEnabled: Bool {
        didSet {
            defaults.set(isHapticsEnabled, forKey: hapticsKey)
        }
    }
    var isSpeakerOutputEnabled: Bool {
        didSet {
            defaults.set(isSpeakerOutputEnabled, forKey: forceSpeakerKey)
        }
    }

    private init() {
        tintId = defaults.string(forKey: tintIdKey) ?? "follow_theme"
        if defaults.object(forKey: tintHueKey) != nil {
            customHue = min(max(CGFloat(defaults.double(forKey: tintHueKey)), 0.0), 1.0)
            customSaturation = min(max(CGFloat(defaults.double(forKey: tintSatKey)), 0.0), 1.0)
            customBrightness = min(max(CGFloat(defaults.double(forKey: tintBriKey)), 0.15), 1.0)
        } else {
            customHue = 0.60
            customSaturation = 0.74
            customBrightness = 0.92
        }
        isClickSoundEnabled = (defaults.object(forKey: clickSoundKey) as? Bool) ?? true
        isHapticsEnabled = (defaults.object(forKey: hapticsKey) as? Bool) ?? true
        isSpeakerOutputEnabled = (defaults.object(forKey: forceSpeakerKey) as? Bool) ?? false
    }

    var isCustomTintActive: Bool {
        return tintId != "follow_theme"
    }

    var tintDisplayName: String {
        if tintId == "custom" {
            return "Custom"
        }
        if let preset = IPodTintPreset.allPresets.first(where: { $0.id == tintId }) {
            return preset.name
        }
        return "Follow Theme"
    }

    var customColor: UIColor {
        return UIColor(hue: customHue, saturation: customSaturation, brightness: customBrightness, alpha: 1.0)
    }

    func activeRawTintColor(for theme: IPodColorTheme) -> UIColor? {
        if tintId == "follow_theme" {
            return nil
        }
        if tintId == "custom" {
            return customColor
        }
        if let preset = IPodTintPreset.allPresets.first(where: { $0.id == tintId }), let color = preset.color {
            return color
        }
        return nil
    }

    func setPreset(id: String) {
        tintId = id
        persistTintValues()
    }

    func setCustomHSB(hue: CGFloat, saturation: CGFloat, brightness: CGFloat) {
        tintId = "custom"
        customHue = min(max(hue, 0.0), 1.0)
        customSaturation = min(max(saturation, 0.0), 1.0)
        customBrightness = min(max(brightness, 0.15), 1.0)
        persistTintValues()
    }

    func persistAllToUserDefaults() {
        persistTintValues()
        defaults.set(isClickSoundEnabled, forKey: clickSoundKey)
        defaults.set(isHapticsEnabled, forKey: hapticsKey)
        defaults.set(isSpeakerOutputEnabled, forKey: forceSpeakerKey)
    }

    private func persistTintValues() {
        defaults.set(tintId, forKey: tintIdKey)
        defaults.set(isCustomTintActive, forKey: tintIsCustomKey)
        defaults.set(Double(customHue), forKey: tintHueKey)
        defaults.set(Double(customSaturation), forKey: tintSatKey)
        defaults.set(Double(customBrightness), forKey: tintBriKey)

        let exportColor: UIColor
        if tintId == "custom" {
            exportColor = customColor
        } else if let preset = IPodTintPreset.allPresets.first(where: { $0.id == tintId }), let c = preset.color {
            exportColor = c
        } else {
            exportColor = UIColor(red: 0.25, green: 0.52, blue: 0.92, alpha: 1.0)
        }
        let rgb = Self.rgbComponents(of: exportColor)
        defaults.set(Double(rgb.r), forKey: tintRKey)
        defaults.set(Double(rgb.g), forKey: tintGKey)
        defaults.set(Double(rgb.b), forKey: tintBKey)
    }

    func resolvedColors(for theme: IPodColorTheme) -> (top: UIColor, bottom: UIColor) {
        guard let raw = activeRawTintColor(for: theme) else {
            return theme.defaultHighlightColors
        }
        let hsb = Self.hsbComponents(of: raw)
        let topHue = hsb.h
        var topSat = hsb.s
        var topBri = hsb.b

        // Keep pale or bright tints crisp and legible on light LCD themes (Sandstone / Glacier)
        if theme != .obsidian {
            if topSat < 0.20 {
                topBri = min(topBri, 0.52)
            } else if topBri > 0.80 {
                topBri = min(topBri, 0.76)
            }
            if topHue > 0.11 && topHue < 0.22 && topBri > 0.72 {
                topBri = 0.68
                topSat = max(topSat, 0.78)
            }
        }

        let topColor = UIColor(hue: topHue, saturation: topSat, brightness: topBri, alpha: 1.0)
        let bottomSat = (topSat < 0.05) ? topSat : min(1.0, topSat * 1.12)
        let bottomBri = max(0.14, topBri * 0.76)
        let bottomColor = UIColor(hue: topHue, saturation: bottomSat, brightness: bottomBri, alpha: 1.0)
        return (topColor, bottomColor)
    }

    static func rgbComponents(of color: UIColor) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 1
        if color.getRed(&r, green: &g, blue: &b, alpha: &a) {
            return (min(max(r, 0), 1), min(max(g, 0), 1), min(max(b, 0), 1))
        }
        if let converted = color.cgColor.converted(to: CGColorSpaceCreateDeviceRGB(), intent: .defaultIntent, options: nil),
           let comps = converted.components, comps.count >= 3 {
            return (min(max(comps[0], 0), 1), min(max(comps[1], 0), 1), min(max(comps[2], 0), 1))
        }
        return (0.25, 0.52, 0.92)
    }

    static func hsbComponents(of color: UIColor) -> (h: CGFloat, s: CGFloat, b: CGFloat) {
        var h: CGFloat = 0
        var s: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 1
        if color.getHue(&h, saturation: &s, brightness: &b, alpha: &a) {
            return (h, s, b)
        }
        let rgb = rgbComponents(of: color)
        let maxC = max(rgb.r, max(rgb.g, rgb.b))
        let minC = min(rgb.r, min(rgb.g, rgb.b))
        let delta = maxC - minC
        var hue: CGFloat = 0
        if delta > 0.0001 {
            if maxC == rgb.r {
                hue = ((rgb.g - rgb.b) / delta).truncatingRemainder(dividingBy: 6)
            } else if maxC == rgb.g {
                hue = ((rgb.b - rgb.r) / delta) + 2
            } else {
                hue = ((rgb.r - rgb.g) / delta) + 4
            }
            hue /= 6.0
            if hue < 0 { hue += 1.0 }
        }
        let sat = maxC > 0.0001 ? (delta / maxC) : 0
        return (hue, sat, maxC)
    }

    static func isLightColor(_ color: UIColor) -> Bool {
        let rgb = rgbComponents(of: color)
        let luminance = 0.299 * rgb.r + 0.587 * rgb.g + 0.114 * rgb.b
        return luminance > 0.68
    }

    static func contrastText(on color: UIColor) -> UIColor {
        return isLightColor(color) ? UIColor(white: 0.10, alpha: 1.0) : .white
    }

    func triggerHapticIfEnabled(style: UIImpactFeedbackGenerator.FeedbackStyle = .medium) {
        guard isHapticsEnabled else { return }
        let haptic = UIImpactFeedbackGenerator(style: style)
        haptic.impactOccurred()
    }
}

enum IPodColorTheme: CaseIterable {
    case obsidian
    case sandstone
    case glacier

    var displayName: String {
        switch self {
        case .obsidian:  return "Obsidian"
        case .sandstone: return "Sandstone"
        case .glacier:   return "Glacier"
        }
    }

    var storageKey: String {
        switch self {
        case .obsidian:  return "obsidian"
        case .sandstone: return "sandstone"
        case .glacier:   return "glacier"
        }
    }

    static func from(storageKey: String?) -> IPodColorTheme {
        switch storageKey {
        case "sandstone": return .sandstone
        case "glacier":   return .glacier
        default:          return .obsidian
        }
    }

    var bootAppleLogoColor: UIColor {
        switch self {
        case .obsidian:  return .white
        case .glacier:   return .black
        case .sandstone: return UIColor(red: 0.42, green: 0.25, blue: 0.12, alpha: 1.0)
        }
    }

    var screenBackground: UIColor {
        switch self {
        case .obsidian:  return UIColor(red: 0.06, green: 0.06, blue: 0.08, alpha: 1.0)
        case .sandstone: return UIColor(red: 0.96, green: 0.92, blue: 0.83, alpha: 1.0)
        case .glacier:   return UIColor(red: 0.96, green: 0.97, blue: 0.99, alpha: 1.0)
        }
    }

    var primaryText: UIColor {
        switch self {
        case .obsidian:  return UIColor(white: 0.96, alpha: 1.0)
        case .sandstone: return UIColor(red: 0.24, green: 0.17, blue: 0.10, alpha: 1.0)
        case .glacier:   return UIColor(white: 0.10, alpha: 1.0)
        }
    }

    var secondaryText: UIColor {
        switch self {
        case .obsidian:  return UIColor(white: 0.62, alpha: 1.0)
        case .sandstone: return UIColor(red: 0.48, green: 0.37, blue: 0.25, alpha: 1.0)
        case .glacier:   return UIColor(white: 0.42, alpha: 1.0)
        }
    }

    var defaultHighlightColors: (top: UIColor, bottom: UIColor) {
        switch self {
        case .obsidian:
            return (
                UIColor(red: 0.25, green: 0.52, blue: 0.92, alpha: 1.0),
                UIColor(red: 0.14, green: 0.36, blue: 0.74, alpha: 1.0)
            )
        case .sandstone:
            return (
                UIColor(red: 0.62, green: 0.42, blue: 0.22, alpha: 1.0),
                UIColor(red: 0.44, green: 0.28, blue: 0.13, alpha: 1.0)
            )
        case .glacier:
            return (
                UIColor(red: 0.24, green: 0.56, blue: 0.94, alpha: 1.0),
                UIColor(red: 0.11, green: 0.38, blue: 0.80, alpha: 1.0)
            )
        }
    }

    var highlightTop: UIColor {
        return IPodAppearancePreferences.shared.resolvedColors(for: self).top
    }

    var highlightBottom: UIColor {
        return IPodAppearancePreferences.shared.resolvedColors(for: self).bottom
    }

    var onHighlightTextColor: UIColor {
        return IPodAppearancePreferences.contrastText(on: highlightTop)
    }

    var usesWhiteObsidianDefaultAccent: Bool {
        return self == .obsidian
    }

    var activeAccentColor: UIColor {
        return usesWhiteObsidianDefaultAccent ? .white : highlightTop
    }

    var activeDeepAccentColor: UIColor {
        return usesWhiteObsidianDefaultAccent ? .white : highlightBottom
    }
}

struct IPodMenuRow {
    let title: String
    let hasSubmenu: Bool
    let valueBadge: String?
    let isPositiveToggle: Bool?
    let badgeDotColor: UIColor?

    init(
        title: String,
        hasSubmenu: Bool,
        valueBadge: String? = nil,
        isPositiveToggle: Bool? = nil,
        badgeDotColor: UIColor? = nil
    ) {
        self.title = title
        self.hasSubmenu = hasSubmenu
        self.valueBadge = valueBadge
        self.isPositiveToggle = isPositiveToggle
        self.badgeDotColor = badgeDotColor
    }
}

class IPodMenuCell: UITableViewCell {
    private let cardBackground = UIView()
    private let highlightGradient = CAGradientLayer()
    let titleLabel = UILabel()
    let arrowLabel = UILabel()
    private let badgeContainer = UIView()
    private let badgeDotView = UIView()
    private let badgeLabel = UILabel()
    private let toggleSwitch = UISwitch()
    private var badgeWidthConstraint: NSLayoutConstraint!
    private var badgeLabelLeadingNoDot: NSLayoutConstraint!
    private var badgeLabelLeadingWithDot: NSLayoutConstraint!

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear

        cardBackground.layer.cornerRadius = 7
        cardBackground.clipsToBounds = true
        cardBackground.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(cardBackground)

        highlightGradient.isHidden = true
        highlightGradient.cornerRadius = 7
        cardBackground.layer.insertSublayer(highlightGradient, at: 0)

        titleLabel.font = UIFont.systemFont(ofSize: 14.5, weight: .semibold)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        cardBackground.addSubview(titleLabel)

        arrowLabel.text = "›"
        arrowLabel.font = UIFont.systemFont(ofSize: 18, weight: .bold)
        arrowLabel.textAlignment = .right
        arrowLabel.translatesAutoresizingMaskIntoConstraints = false
        cardBackground.addSubview(arrowLabel)

        badgeContainer.layer.cornerRadius = 9
        badgeContainer.isHidden = true
        badgeContainer.translatesAutoresizingMaskIntoConstraints = false
        cardBackground.addSubview(badgeContainer)

        badgeDotView.layer.cornerRadius = 4.5
        badgeDotView.layer.borderWidth = 0.8
        badgeDotView.isHidden = true
        badgeDotView.translatesAutoresizingMaskIntoConstraints = false
        badgeContainer.addSubview(badgeDotView)

        badgeLabel.font = UIFont.systemFont(ofSize: 11, weight: .bold)
        badgeLabel.textAlignment = .center
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeContainer.addSubview(badgeLabel)

        toggleSwitch.isUserInteractionEnabled = false
        toggleSwitch.isHidden = true
        toggleSwitch.layer.cornerRadius = 15.5
        toggleSwitch.clipsToBounds = true
        toggleSwitch.transform = CGAffineTransform(scaleX: 0.78, y: 0.78)
        toggleSwitch.translatesAutoresizingMaskIntoConstraints = false
        cardBackground.addSubview(toggleSwitch)

        badgeWidthConstraint = badgeContainer.widthAnchor.constraint(greaterThanOrEqualToConstant: 44)
        badgeLabelLeadingNoDot = badgeLabel.leadingAnchor.constraint(equalTo: badgeContainer.leadingAnchor, constant: 8)
        badgeLabelLeadingWithDot = badgeLabel.leadingAnchor.constraint(equalTo: badgeDotView.trailingAnchor, constant: 5)

        NSLayoutConstraint.activate([
            cardBackground.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 2),
            cardBackground.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -2),
            cardBackground.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 8),
            cardBackground.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),

            titleLabel.leadingAnchor.constraint(equalTo: cardBackground.leadingAnchor, constant: 10),
            titleLabel.centerYAnchor.constraint(equalTo: cardBackground.centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: badgeContainer.leadingAnchor, constant: -8),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: toggleSwitch.leadingAnchor, constant: -2),

            arrowLabel.trailingAnchor.constraint(equalTo: cardBackground.trailingAnchor, constant: -10),
            arrowLabel.centerYAnchor.constraint(equalTo: cardBackground.centerYAnchor),
            arrowLabel.widthAnchor.constraint(equalToConstant: 14),

            toggleSwitch.trailingAnchor.constraint(equalTo: cardBackground.trailingAnchor, constant: -2),
            toggleSwitch.centerYAnchor.constraint(equalTo: cardBackground.centerYAnchor),

            badgeContainer.trailingAnchor.constraint(equalTo: cardBackground.trailingAnchor, constant: -8),
            badgeContainer.centerYAnchor.constraint(equalTo: cardBackground.centerYAnchor),
            badgeContainer.heightAnchor.constraint(equalToConstant: 20),
            badgeWidthConstraint,

            badgeDotView.leadingAnchor.constraint(equalTo: badgeContainer.leadingAnchor, constant: 7),
            badgeDotView.centerYAnchor.constraint(equalTo: badgeContainer.centerYAnchor),
            badgeDotView.widthAnchor.constraint(equalToConstant: 9),
            badgeDotView.heightAnchor.constraint(equalToConstant: 9),

            badgeLabelLeadingNoDot,
            badgeLabel.trailingAnchor.constraint(equalTo: badgeContainer.trailingAnchor, constant: -8),
            badgeLabel.centerYAnchor.constraint(equalTo: badgeContainer.centerYAnchor)
        ])
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        contentView.layoutIfNeeded()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        highlightGradient.frame = cardBackground.bounds
        CATransaction.commit()
    }

    func configure(row: IPodMenuRow, isSelected: Bool, isModernSettings: Bool, theme: IPodColorTheme, animated: Bool = false) {
        titleLabel.text = row.title
        highlightGradient.colors = [theme.highlightTop.cgColor, theme.highlightBottom.cgColor]

        let isToggleRow = (row.isPositiveToggle != nil)
        let hasBadge = (!isToggleRow && row.valueBadge != nil)
        badgeContainer.isHidden = !hasBadge
        badgeLabel.text = row.valueBadge
        toggleSwitch.isHidden = !isToggleRow
        arrowLabel.isHidden = isToggleRow || !row.hasSubmenu || hasBadge

        if let dotColor = row.badgeDotColor, hasBadge {
            badgeDotView.isHidden = false
            badgeDotView.backgroundColor = dotColor
            badgeLabelLeadingNoDot.isActive = false
            badgeLabelLeadingWithDot.isActive = true
        } else {
            badgeDotView.isHidden = true
            badgeLabelLeadingWithDot.isActive = false
            badgeLabelLeadingNoDot.isActive = true
        }

        if isModernSettings {
            cardBackground.backgroundColor = theme == .obsidian
                ? UIColor(white: 1.0, alpha: 0.06)
                : UIColor(white: 0.0, alpha: 0.045)
        } else {
            cardBackground.backgroundColor = .clear
        }

        let onHighlightFg = theme.onHighlightTextColor
        let isLightHighlight = IPodAppearancePreferences.isLightColor(theme.highlightTop)

        if let isOn = row.isPositiveToggle {
            toggleSwitch.onTintColor = theme.highlightTop
            if isSelected {
                toggleSwitch.tintColor = .clear
                toggleSwitch.backgroundColor = isLightHighlight ? UIColor(white: 0.10, alpha: 0.22) : UIColor(white: 0.0, alpha: 0.26)
                toggleSwitch.layer.borderWidth = 1.5
                toggleSwitch.layer.borderColor = (isLightHighlight ? UIColor(white: 0.10, alpha: 0.48) : UIColor(white: 1.0, alpha: 0.78)).cgColor
            } else {
                toggleSwitch.tintColor = (theme == .obsidian) ? UIColor(white: 1.0, alpha: 0.28) : UIColor(white: 0.0, alpha: 0.16)
                toggleSwitch.backgroundColor = (theme == .obsidian) ? UIColor(white: 1.0, alpha: 0.14) : UIColor(white: 0.0, alpha: 0.06)
                toggleSwitch.layer.borderWidth = 0.0
                toggleSwitch.layer.borderColor = UIColor.clear.cgColor
            }
            if toggleSwitch.isOn != isOn {
                toggleSwitch.setOn(isOn, animated: animated)
            }
        }

        if isSelected {
            highlightGradient.isHidden = false
            titleLabel.textColor = onHighlightFg
            arrowLabel.textColor = onHighlightFg
            let selectedPillBg = isLightHighlight ? UIColor(white: 0.10, alpha: 0.88) : UIColor(white: 1.0, alpha: 0.94)
            let selectedPillFg = isLightHighlight ? UIColor.white : theme.highlightBottom
            badgeContainer.backgroundColor = selectedPillBg
            badgeLabel.textColor = selectedPillFg
            badgeDotView.layer.borderColor = (isLightHighlight ? UIColor(white: 1.0, alpha: 0.35) : UIColor(white: 0.0, alpha: 0.25)).cgColor
        } else {
            highlightGradient.isHidden = true
            titleLabel.textColor = theme.primaryText
            arrowLabel.textColor = theme.secondaryText
            badgeContainer.backgroundColor = theme.highlightTop
            badgeLabel.textColor = onHighlightFg
            badgeDotView.layer.borderColor = (isLightHighlight ? UIColor(white: 0.0, alpha: 0.28) : UIColor(white: 1.0, alpha: 0.40)).cgColor
        }

        setNeedsLayout()
        layoutIfNeeded()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        highlightGradient.frame = cardBackground.bounds
        CATransaction.commit()
    }

    required init?(coder: NSCoder) { fatalError() }
}

// MARK: - Cover Flow Cell
class IPodCoverFlowCell: UICollectionViewCell {
    let coverImageView = UIImageView()
    let reflectionClipView = UIView()
    let reflectionImageView = UIImageView()
    var reflectionClipHeightConstraint: NSLayoutConstraint!
    private var coverTopConstraint: NSLayoutConstraint!
    private var coverWidthConstraint: NSLayoutConstraint!
    private var coverHeightConstraint: NSLayoutConstraint!
    private var reflectionWidthConstraint: NSLayoutConstraint!
    private var reflectionImageWidthConstraint: NSLayoutConstraint!
    private var reflectionImageHeightConstraint: NSLayoutConstraint!
    private var currentCoverWidth: CGFloat = 100
    private var currentCoverHeight: CGFloat = 100
    private var currentReflectionHeight: CGFloat = 76
    private let reflectionMask = CAGradientLayer()
    private let selectionDimView = UIView()
    private let selectionCheckBadge = UIImageView()
    private let videoBadgeContainer = UIView()
    private let videoBadgeStack = UIStackView()
    private let videoBadgeIconView = UIImageView()
    private let videoBadgeLabel = UILabel()
    private let videoDateContainer = UIView()
    private let videoDateLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        clipsToBounds = false

        coverImageView.contentMode = .scaleAspectFill
        coverImageView.clipsToBounds = true
        coverImageView.layer.borderWidth = 0
        coverImageView.layer.borderColor = nil
        coverImageView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(coverImageView)

        selectionDimView.backgroundColor = UIColor.black.withAlphaComponent(0.46)
        selectionDimView.isHidden = true
        selectionDimView.alpha = 0.0
        selectionDimView.translatesAutoresizingMaskIntoConstraints = false
        coverImageView.addSubview(selectionDimView)

        selectionCheckBadge.contentMode = .scaleAspectFit
        selectionCheckBadge.isHidden = true
        selectionCheckBadge.alpha = 0.0
        selectionCheckBadge.layer.shadowColor = UIColor.black.cgColor
        selectionCheckBadge.layer.shadowOpacity = 0.40
        selectionCheckBadge.layer.shadowRadius = 4.0
        selectionCheckBadge.layer.shadowOffset = CGSize(width: 0, height: 1.5)
        selectionCheckBadge.translatesAutoresizingMaskIntoConstraints = false
        coverImageView.addSubview(selectionCheckBadge)

        videoBadgeContainer.isHidden = true
        videoBadgeContainer.layer.cornerRadius = 4.0
        videoBadgeContainer.clipsToBounds = true
        videoBadgeContainer.translatesAutoresizingMaskIntoConstraints = false
        coverImageView.addSubview(videoBadgeContainer)

        videoBadgeStack.axis = .horizontal
        videoBadgeStack.alignment = .center
        videoBadgeStack.spacing = 2.5
        videoBadgeStack.translatesAutoresizingMaskIntoConstraints = false
        videoBadgeContainer.addSubview(videoBadgeStack)

        videoBadgeIconView.image = makeLiveBroadcastIcon(size: CGSize(width: 11, height: 9))
        videoBadgeIconView.contentMode = .scaleAspectFit
        videoBadgeIconView.tintColor = .white
        videoBadgeIconView.isHidden = true
        videoBadgeIconView.translatesAutoresizingMaskIntoConstraints = false
        videoBadgeIconView.widthAnchor.constraint(equalToConstant: 11).isActive = true
        videoBadgeIconView.heightAnchor.constraint(equalToConstant: 9).isActive = true
        videoBadgeStack.addArrangedSubview(videoBadgeIconView)

        videoBadgeLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .bold)
        videoBadgeLabel.textColor = .white
        videoBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        videoBadgeStack.addArrangedSubview(videoBadgeLabel)

        videoDateContainer.isHidden = true
        videoDateContainer.backgroundColor = UIColor.black.withAlphaComponent(0.72)
        videoDateContainer.layer.cornerRadius = 3.5
        videoDateContainer.clipsToBounds = true
        videoDateContainer.translatesAutoresizingMaskIntoConstraints = false
        coverImageView.addSubview(videoDateContainer)

        videoDateLabel.font = UIFont.systemFont(ofSize: 8.5, weight: .semibold)
        videoDateLabel.textColor = .white
        videoDateLabel.lineBreakMode = .byTruncatingTail
        videoDateLabel.translatesAutoresizingMaskIntoConstraints = false
        videoDateContainer.addSubview(videoDateLabel)

        reflectionClipView.clipsToBounds = true
        reflectionClipView.isUserInteractionEnabled = false
        reflectionClipView.translatesAutoresizingMaskIntoConstraints = false
        contentView.insertSubview(reflectionClipView, belowSubview: coverImageView)

        reflectionImageView.contentMode = .scaleAspectFill
        reflectionImageView.clipsToBounds = true
        reflectionImageView.alpha = 0.34
        reflectionImageView.transform = CGAffineTransform(scaleX: 1.0, y: -1.0)
        reflectionImageView.translatesAutoresizingMaskIntoConstraints = false
        reflectionClipView.addSubview(reflectionImageView)

        reflectionMask.colors = [
            UIColor.white.cgColor,
            UIColor(white: 1.0, alpha: 0.45).cgColor,
            UIColor.clear.cgColor,
            UIColor.clear.cgColor
        ]
        reflectionMask.locations = [0.0, 0.45, 0.95, 1.0]
        reflectionClipView.layer.mask = reflectionMask

        coverTopConstraint = coverImageView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6)
        coverWidthConstraint = coverImageView.widthAnchor.constraint(equalToConstant: 100)
        coverHeightConstraint = coverImageView.heightAnchor.constraint(equalToConstant: 100)
        reflectionWidthConstraint = reflectionClipView.widthAnchor.constraint(equalToConstant: 100)
        reflectionClipHeightConstraint = reflectionClipView.heightAnchor.constraint(equalToConstant: 76)
        reflectionImageWidthConstraint = reflectionImageView.widthAnchor.constraint(equalToConstant: 100)
        reflectionImageHeightConstraint = reflectionImageView.heightAnchor.constraint(equalToConstant: 100)

        NSLayoutConstraint.activate([
            coverTopConstraint,
            coverImageView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            coverWidthConstraint,
            coverHeightConstraint,

            selectionDimView.topAnchor.constraint(equalTo: coverImageView.topAnchor),
            selectionDimView.bottomAnchor.constraint(equalTo: coverImageView.bottomAnchor),
            selectionDimView.leadingAnchor.constraint(equalTo: coverImageView.leadingAnchor),
            selectionDimView.trailingAnchor.constraint(equalTo: coverImageView.trailingAnchor),

            selectionCheckBadge.centerXAnchor.constraint(equalTo: coverImageView.centerXAnchor),
            selectionCheckBadge.centerYAnchor.constraint(equalTo: coverImageView.centerYAnchor),
            selectionCheckBadge.widthAnchor.constraint(equalToConstant: 30),
            selectionCheckBadge.heightAnchor.constraint(equalToConstant: 30),

            videoBadgeContainer.trailingAnchor.constraint(equalTo: coverImageView.trailingAnchor, constant: -5),
            videoBadgeContainer.bottomAnchor.constraint(equalTo: coverImageView.bottomAnchor, constant: -5),

            videoBadgeStack.topAnchor.constraint(equalTo: videoBadgeContainer.topAnchor, constant: 2),
            videoBadgeStack.bottomAnchor.constraint(equalTo: videoBadgeContainer.bottomAnchor, constant: -2),
            videoBadgeStack.leadingAnchor.constraint(equalTo: videoBadgeContainer.leadingAnchor, constant: 4.5),
            videoBadgeStack.trailingAnchor.constraint(equalTo: videoBadgeContainer.trailingAnchor, constant: -4.5),

            videoDateContainer.topAnchor.constraint(equalTo: coverImageView.topAnchor, constant: 5),
            videoDateContainer.leadingAnchor.constraint(equalTo: coverImageView.leadingAnchor, constant: 5),
            videoDateContainer.trailingAnchor.constraint(lessThanOrEqualTo: coverImageView.trailingAnchor, constant: -5),

            videoDateLabel.topAnchor.constraint(equalTo: videoDateContainer.topAnchor, constant: 2),
            videoDateLabel.bottomAnchor.constraint(equalTo: videoDateContainer.bottomAnchor, constant: -2),
            videoDateLabel.leadingAnchor.constraint(equalTo: videoDateContainer.leadingAnchor, constant: 4.5),
            videoDateLabel.trailingAnchor.constraint(equalTo: videoDateContainer.trailingAnchor, constant: -4.5),

            reflectionClipView.topAnchor.constraint(equalTo: coverImageView.bottomAnchor, constant: 1),
            reflectionClipView.centerXAnchor.constraint(equalTo: coverImageView.centerXAnchor),
            reflectionWidthConstraint,
            reflectionClipHeightConstraint,

            reflectionImageView.topAnchor.constraint(equalTo: reflectionClipView.topAnchor),
            reflectionImageView.centerXAnchor.constraint(equalTo: reflectionClipView.centerXAnchor),
            reflectionImageWidthConstraint,
            reflectionImageHeightConstraint
        ])
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        contentView.transform = .identity
        contentView.alpha = 1.0
        coverImageView.transform = .identity
        coverImageView.alpha = 1.0
        reflectionClipView.transform = .identity
        reflectionClipHeightConstraint.constant = 76
        setReflectionRevealed(true, animated: false)
        reflectionImageView.transform = CGAffineTransform(scaleX: 1.0, y: -1.0)
        reflectionImageView.alpha = 0.34
        selectionDimView.isHidden = true
        selectionDimView.alpha = 0.0
        selectionCheckBadge.isHidden = true
        selectionCheckBadge.alpha = 0.0
        selectionCheckBadge.transform = .identity
        videoBadgeContainer.isHidden = true
        videoBadgeIconView.isHidden = true
        videoBadgeLabel.text = nil
        videoDateContainer.isHidden = true
        videoDateLabel.text = nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        reflectionMask.frame = CGRect(x: 0, y: 0, width: currentCoverWidth, height: currentReflectionHeight)
        CATransaction.commit()
    }

    func setReflectionRevealed(_ revealed: Bool, animated: Bool) {
        let settled: [NSNumber] = [0.0, 0.45, 0.95, 1.0]
        let hidden: [NSNumber] = [0.0, 0.0, 0.0, 1.0]
        reflectionMask.removeAnimation(forKey: "revealLocations")
        guard animated && revealed else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            reflectionMask.locations = revealed ? settled : hidden
            CATransaction.commit()
            return
        }
        let anim = CABasicAnimation(keyPath: "locations")
        anim.fromValue = hidden
        anim.toValue = settled
        anim.duration = 0.54
        anim.beginTime = CACurrentMediaTime() + 0.02
        anim.fillMode = .backwards
        anim.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        reflectionMask.locations = settled
        CATransaction.commit()
        reflectionMask.add(anim, forKey: "revealLocations")
    }

    func configure(
        image: UIImage?,
        showReflection: Bool = true,
        isPickerSelected: Bool = false,
        accentColor: UIColor = .systemBlue,
        videoBadgeText: String? = nil,
        isLiveBadge: Bool = false,
        liveBadgeColor: UIColor = .systemBlue,
        isVideoAspect: Bool = false,
        videoDateText: String? = nil
    ) {
        let targetW: CGFloat = isVideoAspect ? 178.0 : 100.0
        let targetH: CGFloat = 100.0
        let targetTop: CGFloat = 6.0
        let targetRefH: CGFloat = 76.0
        currentCoverWidth = targetW
        currentCoverHeight = targetH
        currentReflectionHeight = targetRefH

        coverTopConstraint.constant = targetTop
        coverWidthConstraint.constant = targetW
        coverHeightConstraint.constant = targetH
        reflectionWidthConstraint.constant = targetW
        reflectionImageWidthConstraint.constant = targetW
        reflectionImageHeightConstraint.constant = targetH
        coverImageView.contentMode = (isVideoAspect && !showReflection) ? .scaleAspectFit : .scaleAspectFill
        let cornerR: CGFloat = (isVideoAspect && showReflection) ? 5.0 : 0.0
        coverImageView.layer.cornerRadius = cornerR
        reflectionImageView.layer.cornerRadius = cornerR

        contentView.transform = .identity
        contentView.alpha = 1.0
        coverImageView.transform = .identity
        coverImageView.alpha = 1.0
        coverImageView.image = image
        reflectionClipView.isHidden = !showReflection
        reflectionClipView.transform = .identity
        reflectionClipHeightConstraint.constant = targetRefH
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        reflectionMask.frame = CGRect(x: 0, y: 0, width: targetW, height: targetRefH)
        CATransaction.commit()
        setReflectionRevealed(showReflection, animated: false)
        reflectionImageView.isHidden = !showReflection
        reflectionImageView.alpha = showReflection ? 0.34 : 0.0
        reflectionImageView.transform = CGAffineTransform(scaleX: 1.0, y: -1.0)
        reflectionImageView.image = showReflection ? image : nil
        setSelectionOverlay(isSelected: isPickerSelected, accentColor: accentColor, animated: false)

        if let badgeText = videoBadgeText, !badgeText.isEmpty {
            videoBadgeContainer.isHidden = false
            videoBadgeLabel.text = badgeText
            if isLiveBadge {
                videoBadgeIconView.isHidden = false
                videoBadgeContainer.backgroundColor = liveBadgeColor
                videoBadgeContainer.layer.cornerRadius = 4.5
                videoBadgeLabel.font = UIFont.systemFont(ofSize: 8.5, weight: .heavy)
            } else {
                videoBadgeIconView.isHidden = true
                videoBadgeContainer.backgroundColor = UIColor.black.withAlphaComponent(0.76)
                videoBadgeContainer.layer.cornerRadius = 3.5
                videoBadgeLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .bold)
            }
        } else {
            videoBadgeContainer.isHidden = true
            videoBadgeIconView.isHidden = true
            videoBadgeLabel.text = nil
        }

        if let dateText = videoDateText, !dateText.isEmpty, !isLiveBadge {
            videoDateContainer.isHidden = false
            videoDateLabel.text = dateText
        } else {
            videoDateContainer.isHidden = true
            videoDateLabel.text = nil
        }
    }

    func setSelectionOverlay(isSelected: Bool, accentColor: UIColor, animated: Bool) {
        if isSelected {
            selectionCheckBadge.image = makeCheckBadgeImage(accentColor: accentColor)
        }
        let applyState = {
            self.selectionDimView.isHidden = !isSelected
            self.selectionDimView.alpha = isSelected ? 1.0 : 0.0
            self.selectionCheckBadge.isHidden = !isSelected
            self.selectionCheckBadge.alpha = isSelected ? 1.0 : 0.0
            self.selectionCheckBadge.transform = .identity
        }
        guard animated else {
            applyState()
            return
        }
        if isSelected {
            selectionDimView.isHidden = false
            selectionCheckBadge.isHidden = false
            selectionCheckBadge.transform = CGAffineTransform(scaleX: 0.78, y: 0.78)
            UIView.animate(
                withDuration: 0.11,
                delay: 0,
                options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]
            ) {
                applyState()
            }
        } else {
            UIView.animate(
                withDuration: 0.10,
                delay: 0,
                options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState],
                animations: {
                    self.selectionDimView.alpha = 0.0
                    self.selectionCheckBadge.alpha = 0.0
                    self.selectionCheckBadge.transform = CGAffineTransform(scaleX: 0.80, y: 0.80)
                },
                completion: { _ in
                    self.selectionDimView.isHidden = true
                    self.selectionCheckBadge.isHidden = true
                    self.selectionCheckBadge.transform = .identity
                }
            )
        }
    }

    private func makeCheckBadgeImage(accentColor: UIColor) -> UIImage? {
        let size = CGSize(width: 30, height: 30)
        UIGraphicsBeginImageContextWithOptions(size, false, 0)
        defer { UIGraphicsEndImageContext() }
        guard let ctx = UIGraphicsGetCurrentContext() else { return nil }

        let circleRect = CGRect(origin: .zero, size: size).insetBy(dx: 1.5, dy: 1.5)
        ctx.setFillColor(accentColor.cgColor)
        ctx.fillEllipse(in: circleRect)

        ctx.setStrokeColor(UIColor(white: 1.0, alpha: 0.92).cgColor)
        ctx.setLineWidth(1.6)
        ctx.strokeEllipse(in: circleRect)

        let tick = UIBezierPath()
        tick.move(to: CGPoint(x: 9.2, y: 15.2))
        tick.addLine(to: CGPoint(x: 13.4, y: 19.6))
        tick.addLine(to: CGPoint(x: 21.0, y: 11.2))
        tick.lineWidth = 2.6
        tick.lineCapStyle = .round
        tick.lineJoinStyle = .round
        UIColor.white.setStroke()
        tick.stroke()

        return UIGraphicsGetImageFromCurrentImageContext()
    }

    private func makeLiveBroadcastIcon(size: CGSize) -> UIImage? {
        UIGraphicsBeginImageContextWithOptions(size, false, 0)
        defer { UIGraphicsEndImageContext() }
        guard let ctx = UIGraphicsGetCurrentContext() else { return nil }

        let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fillEllipse(in: CGRect(x: center.x - 1.25, y: center.y - 1.25, width: 2.5, height: 2.5))

        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setLineWidth(1.15)
        ctx.setLineCap(.round)

        let innerR: CGFloat = 2.9
        let outerR: CGFloat = 4.6
        let innerSpan: CGFloat = 0.65
        let outerSpan: CGFloat = 0.78

        // Right arcs
        ctx.addArc(center: center, radius: innerR, startAngle: -innerSpan, endAngle: innerSpan, clockwise: false)
        ctx.strokePath()
        ctx.addArc(center: center, radius: outerR, startAngle: -outerSpan, endAngle: outerSpan, clockwise: false)
        ctx.strokePath()

        // Left arcs
        ctx.addArc(center: center, radius: innerR, startAngle: .pi - innerSpan, endAngle: .pi + innerSpan, clockwise: false)
        ctx.strokePath()
        ctx.addArc(center: center, radius: outerR, startAngle: .pi - outerSpan, endAngle: .pi + outerSpan, clockwise: false)
        ctx.strokePath()

        return UIGraphicsGetImageFromCurrentImageContext()?.withRenderingMode(.alwaysTemplate)
    }

    required init?(coder: NSCoder) { fatalError() }
}

final class IPodCircularLoadingView: UIView {
    private let trackLayer = CAShapeLayer()
    private let arcLayer = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        isUserInteractionEnabled = false

        trackLayer.fillColor = UIColor.clear.cgColor
        trackLayer.lineWidth = 2.6
        layer.addSublayer(trackLayer)

        arcLayer.fillColor = UIColor.clear.cgColor
        arcLayer.lineWidth = 2.6
        arcLayer.lineCap = .round
        arcLayer.strokeStart = 0.0
        arcLayer.strokeEnd = 0.0
        layer.addSublayer(arcLayer)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = max(1.0, min(bounds.width, bounds.height) / 2.0 - 2.0)
        let path = UIBezierPath(
            arcCenter: center,
            radius: radius,
            startAngle: -CGFloat.pi / 2.0,
            endAngle: 1.5 * CGFloat.pi,
            clockwise: true
        ).cgPath
        trackLayer.frame = bounds
        trackLayer.path = path
        arcLayer.frame = bounds
        arcLayer.path = path
    }

    func setColor(_ color: UIColor) {
        trackLayer.strokeColor = color.withAlphaComponent(0.22).cgColor
        arcLayer.strokeColor = color.withAlphaComponent(0.92).cgColor
    }

    func setProgress(_ progress: CGFloat) {
        let clamped = min(max(progress, 0.0), 1.0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        arcLayer.strokeEnd = clamped
        CATransaction.commit()
    }
}

final class IPodDownloadStatusButton: UIControl {
    private let iconImageView = UIImageView()
    private let progressRing = IPodCircularLoadingView()
    private var currentState: IPodTrackDownloadState = .notDownloaded
    private var currentTheme: IPodColorTheme = .obsidian

    override var isHighlighted: Bool {
        didSet {
            alpha = isHighlighted ? 0.55 : 1.0
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false

        iconImageView.contentMode = .scaleAspectFit
        iconImageView.isUserInteractionEnabled = false
        iconImageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconImageView)

        progressRing.isHidden = true
        progressRing.isUserInteractionEnabled = false
        progressRing.translatesAutoresizingMaskIntoConstraints = false
        addSubview(progressRing)

        NSLayoutConstraint.activate([
            iconImageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconImageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconImageView.widthAnchor.constraint(equalToConstant: 16),
            iconImageView.heightAnchor.constraint(equalToConstant: 16),

            progressRing.centerXAnchor.constraint(equalTo: centerXAnchor),
            progressRing.centerYAnchor.constraint(equalTo: centerYAnchor),
            progressRing.widthAnchor.constraint(equalToConstant: 16),
            progressRing.heightAnchor.constraint(equalToConstant: 16)
        ])

        renderState()
    }

    required init?(coder: NSCoder) { fatalError() }

    func applyTheme(_ theme: IPodColorTheme) {
        currentTheme = theme
        renderState()
    }

    func setState(_ state: IPodTrackDownloadState) {
        currentState = state
        renderState()
    }

    private func renderState() {
        isUserInteractionEnabled = false
        switch currentState {
        case .notDownloaded:
            progressRing.isHidden = true
            progressRing.setProgress(0.0)
            iconImageView.isHidden = false
            iconImageView.image = makeDownloadTrayIcon()
            iconImageView.tintColor = currentTheme.secondaryText

        case .downloading(let progress):
            iconImageView.isHidden = true
            progressRing.isHidden = false
            let ringColor = currentTheme.activeAccentColor
            progressRing.setColor(ringColor)
            progressRing.setProgress(CGFloat(progress))

        case .downloaded:
            progressRing.isHidden = true
            progressRing.setProgress(0.0)
            iconImageView.isHidden = false
            iconImageView.image = makeDownloadedCheckIcon()
            iconImageView.tintColor = currentTheme.activeAccentColor
        }
    }

    private func makeDownloadTrayIcon() -> UIImage? {
        let size = CGSize(width: 16, height: 16)
        UIGraphicsBeginImageContextWithOptions(size, false, 0)
        defer { UIGraphicsEndImageContext() }
        guard let ctx = UIGraphicsGetCurrentContext() else { return nil }

        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setLineWidth(1.6)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        // Arrow down shaft + head
        ctx.move(to: CGPoint(x: 8.0, y: 2.2))
        ctx.addLine(to: CGPoint(x: 8.0, y: 10.2))
        ctx.move(to: CGPoint(x: 5.0, y: 7.4))
        ctx.addLine(to: CGPoint(x: 8.0, y: 10.5))
        ctx.addLine(to: CGPoint(x: 11.0, y: 7.4))

        // Tray
        ctx.move(to: CGPoint(x: 2.6, y: 11.2))
        ctx.addLine(to: CGPoint(x: 2.6, y: 13.5))
        ctx.addLine(to: CGPoint(x: 13.4, y: 13.5))
        ctx.addLine(to: CGPoint(x: 13.4, y: 11.2))
        ctx.strokePath()

        return UIGraphicsGetImageFromCurrentImageContext()?.withRenderingMode(.alwaysTemplate)
    }

    private func makeDownloadedCheckIcon() -> UIImage? {
        let size = CGSize(width: 16, height: 16)
        UIGraphicsBeginImageContextWithOptions(size, false, 0)
        defer { UIGraphicsEndImageContext() }
        guard let ctx = UIGraphicsGetCurrentContext() else { return nil }

        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setLineWidth(1.5)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        ctx.addEllipse(in: CGRect(x: 1.5, y: 1.5, width: 13.0, height: 13.0))
        ctx.strokePath()

        ctx.setLineWidth(1.7)
        ctx.move(to: CGPoint(x: 5.0, y: 8.2))
        ctx.addLine(to: CGPoint(x: 7.1, y: 10.4))
        ctx.addLine(to: CGPoint(x: 11.2, y: 5.8))
        ctx.strokePath()

        return UIGraphicsGetImageFromCurrentImageContext()?.withRenderingMode(.alwaysTemplate)
    }
}

struct IPodLCDModalAction {
    enum Style {
        case cancel
        case primary
        case destructive
    }
    enum IconKind {
        case download
        case cancelDownload
        case trash
        case speaker
        case headphones
    }
    let title: String
    let style: Style
    let iconKind: IconKind?
    let handler: ((String?) -> Void)?

    init(
        title: String,
        style: Style,
        iconKind: IconKind? = nil,
        handler: ((String?) -> Void)? = nil
    ) {
        self.title = title
        self.style = style
        self.iconKind = iconKind
        self.handler = handler
    }
}

final class IPodLCDModalView: UIView, UITextFieldDelegate, UITableViewDataSource, UITableViewDelegate {
    private let cardView = UIView()
    private let contentStack = UIStackView()
    private let titleLabel = UILabel()
    private let messageLabel = UILabel()
    private let textField = UITextField()
    private let listTableView = UITableView()
    private let actionsStack = UIStackView()
    private let hintLabel = UILabel()

    private var currentTheme: IPodColorTheme = .obsidian
    private var actions: [IPodLCDModalAction] = []
    private var actionButtons: [UIButton] = []
    private var tileIconViews: [UIImageView] = []
    private var tileTitleLabels: [UILabel] = []
    private var listItems: [String] = []
    private var selectedListIndex: Int = 0
    private var focusedActionIndex: Int = 0
    private var hasTextField: Bool = false
    private var hasListPicker: Bool = false
    private var onListItemSelected: ((Int) -> Void)?
    private var onKeyboardSubmitHandler: ((String?) -> Void)?
    private var onWheelConfirmHandler: (() -> Void)?
    private var onCancelHandler: (() -> Void)?
    private var modalToken: Int = 0
    private var listHeightConstraint: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        alpha = 0.0
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupUI() {
        isUserInteractionEnabled = false
        cardView.layer.cornerRadius = 11
        cardView.layer.borderWidth = 1.0
        cardView.layer.shadowColor = UIColor.black.cgColor
        cardView.layer.shadowOpacity = 0.30
        cardView.layer.shadowRadius = 14
        cardView.layer.shadowOffset = CGSize(width: 0, height: 6)
        cardView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(cardView)

        contentStack.axis = .vertical
        contentStack.spacing = 8
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(contentStack)

        titleLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .bold)
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 2
        contentStack.addArrangedSubview(titleLabel)

        messageLabel.font = UIFont.systemFont(ofSize: 11.5, weight: .medium)
        messageLabel.textAlignment = .center
        messageLabel.numberOfLines = 3
        contentStack.addArrangedSubview(messageLabel)

        textField.font = UIFont.systemFont(ofSize: 12.5, weight: .semibold)
        textField.layer.cornerRadius = 7
        textField.layer.borderWidth = 1.0
        textField.clearButtonMode = .never
        textField.autocorrectionType = .no
        textField.enablesReturnKeyAutomatically = false
        textField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 9, height: 32))
        textField.leftViewMode = .always
        textField.rightView = UIView(frame: CGRect(x: 0, y: 0, width: 9, height: 32))
        textField.rightViewMode = .always

        textField.delegate = self
        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.heightAnchor.constraint(equalToConstant: 32).isActive = true
        contentStack.addArrangedSubview(textField)

        listTableView.dataSource = self
        listTableView.delegate = self
        listTableView.isUserInteractionEnabled = false
        listTableView.register(UITableViewCell.self, forCellReuseIdentifier: "ModalListCell")
        listTableView.rowHeight = 32
        listTableView.separatorStyle = .none
        listTableView.layer.cornerRadius = 7
        listTableView.layer.borderWidth = 0.8
        listTableView.translatesAutoresizingMaskIntoConstraints = false
        listHeightConstraint = listTableView.heightAnchor.constraint(equalToConstant: 96)
        listHeightConstraint.isActive = true
        contentStack.addArrangedSubview(listTableView)

        actionsStack.spacing = 7
        contentStack.addArrangedSubview(actionsStack)

        hintLabel.font = UIFont.systemFont(ofSize: 10.5, weight: .medium)
        hintLabel.textAlignment = .center
        hintLabel.numberOfLines = 1
        hintLabel.isHidden = true
        contentStack.addArrangedSubview(hintLabel)

        NSLayoutConstraint.activate([
            cardView.centerXAnchor.constraint(equalTo: centerXAnchor),
            cardView.centerYAnchor.constraint(equalTo: centerYAnchor),
            cardView.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 18),
            cardView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -18),
            {
                let c = cardView.widthAnchor.constraint(equalToConstant: 280)
                c.priority = .defaultHigh
                return c
            }(),

            contentStack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 12),
            contentStack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -12),
            contentStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            contentStack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12)
        ])
    }

    func applyTheme(_ theme: IPodColorTheme) {
        currentTheme = theme
        backgroundColor = UIColor.black.withAlphaComponent(theme == .obsidian ? 0.56 : 0.34)

        switch theme {
        case .obsidian:
            cardView.backgroundColor = UIColor(red: 0.11, green: 0.11, blue: 0.14, alpha: 0.97)
            cardView.layer.borderColor = UIColor(white: 1.0, alpha: 0.16).cgColor
            textField.backgroundColor = UIColor(white: 1.0, alpha: 0.14)
            textField.layer.borderColor = UIColor(white: 1.0, alpha: 0.22).cgColor
            textField.keyboardAppearance = .dark
            listTableView.backgroundColor = UIColor(white: 1.0, alpha: 0.05)
            listTableView.layer.borderColor = UIColor(white: 1.0, alpha: 0.12).cgColor
        case .sandstone:
            cardView.backgroundColor = UIColor(red: 0.98, green: 0.95, blue: 0.88, alpha: 0.98)
            cardView.layer.borderColor = theme.highlightTop.withAlphaComponent(0.32).cgColor
            textField.backgroundColor = UIColor(red: 0.93, green: 0.88, blue: 0.78, alpha: 0.85)
            textField.layer.borderColor = theme.highlightTop.withAlphaComponent(0.28).cgColor
            textField.keyboardAppearance = .light
            listTableView.backgroundColor = UIColor(red: 0.94, green: 0.89, blue: 0.80, alpha: 0.75)
            listTableView.layer.borderColor = theme.highlightTop.withAlphaComponent(0.24).cgColor
        case .glacier:
            cardView.backgroundColor = UIColor(white: 0.99, alpha: 0.98)
            cardView.layer.borderColor = UIColor(white: 0.0, alpha: 0.12).cgColor
            textField.backgroundColor = UIColor(white: 0.94, alpha: 1.0)
            textField.layer.borderColor = UIColor(white: 0.0, alpha: 0.10).cgColor
            textField.keyboardAppearance = .light
            listTableView.backgroundColor = UIColor(white: 0.95, alpha: 1.0)
            listTableView.layer.borderColor = UIColor(white: 0.0, alpha: 0.10).cgColor
        }

        titleLabel.textColor = theme.primaryText
        messageLabel.textColor = theme.secondaryText
        hintLabel.textColor = theme.secondaryText.withAlphaComponent(0.82)
        textField.textColor = theme.primaryText
        textField.tintColor = theme.highlightTop
        if let ph = textField.placeholder {
            textField.attributedPlaceholder = NSAttributedString(
                string: ph,
                attributes: [.foregroundColor: theme.secondaryText.withAlphaComponent(0.75)]
            )
        }
        listTableView.reloadData()
        styleActionButtons()
    }

    func presentTextInput(
        title: String,
        message: String?,
        placeholder: String,
        initialText: String = "",
        returnKeyType: UIReturnKeyType,
        actions: [IPodLCDModalAction],
        defaultFocusIndex: Int,
        onKeyboardSubmit: ((String?) -> Void)? = nil,
        hintText: String? = nil,
        onCancel: (() -> Void)?
    ) {
        hasTextField = true
        hasListPicker = false
        isUserInteractionEnabled = true
        textField.isUserInteractionEnabled = true
        listItems = []
        onListItemSelected = nil
        onKeyboardSubmitHandler = onKeyboardSubmit
        onWheelConfirmHandler = nil
        textField.isHidden = false
        textField.text = initialText
        textField.placeholder = placeholder.isEmpty ? nil : placeholder
        textField.returnKeyType = returnKeyType
        textField.enablesReturnKeyAutomatically = false
        textField.autocapitalizationType = .words
        listTableView.isHidden = true
        presentCommon(
            title: title,
            message: message,
            actions: actions,
            defaultFocusIndex: defaultFocusIndex,
            hintText: hintText,
            onCancel: onCancel
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self = self, !self.isHidden else { return }
            self.textField.becomeFirstResponder()
        }
    }

    func presentConfirm(
        title: String,
        message: String?,
        actions: [IPodLCDModalAction],
        defaultFocusIndex: Int = 0,
        onWheelConfirm: (() -> Void)? = nil,
        hintText: String? = nil,
        onCancel: (() -> Void)?
    ) {
        hasTextField = false
        hasListPicker = false
        isUserInteractionEnabled = false
        textField.isUserInteractionEnabled = false
        listItems = []
        onListItemSelected = nil
        onKeyboardSubmitHandler = nil
        onWheelConfirmHandler = onWheelConfirm
        textField.isHidden = true
        textField.resignFirstResponder()
        listTableView.isHidden = true
        presentCommon(
            title: title,
            message: message,
            actions: actions,
            defaultFocusIndex: defaultFocusIndex,
            hintText: hintText,
            onCancel: onCancel
        )
    }

    func presentListPicker(
        title: String,
        message: String?,
        items: [String],
        actions: [IPodLCDModalAction],
        hintText: String? = nil,
        onSelectItem: @escaping (Int) -> Void,
        onCancel: (() -> Void)?
    ) {
        hasTextField = false
        hasListPicker = !items.isEmpty
        isUserInteractionEnabled = false
        textField.isUserInteractionEnabled = false
        listItems = items
        selectedListIndex = 0
        onListItemSelected = onSelectItem
        onKeyboardSubmitHandler = nil
        onWheelConfirmHandler = nil
        textField.isHidden = true
        textField.resignFirstResponder()
        listTableView.isHidden = items.isEmpty
        listHeightConstraint.constant = min(104, CGFloat(max(1, items.count)) * 32)
        listTableView.reloadData()
        if !items.isEmpty {
            listTableView.scrollToRow(at: IndexPath(row: 0, section: 0), at: .top, animated: false)
        }
        presentCommon(title: title, message: message, actions: actions, defaultFocusIndex: 0, hintText: hintText, onCancel: onCancel)
    }

    private func presentCommon(
        title: String,
        message: String?,
        actions: [IPodLCDModalAction],
        defaultFocusIndex: Int,
        hintText: String?,
        onCancel: (() -> Void)?
    ) {
        self.actions = actions
        self.onCancelHandler = onCancel
        self.focusedActionIndex = min(max(0, defaultFocusIndex), max(0, actions.count - 1))

        titleLabel.text = title
        titleLabel.isHidden = title.isEmpty
        if let msg = message, !msg.isEmpty {
            messageLabel.text = msg
            messageLabel.isHidden = false
        } else {
            messageLabel.isHidden = true
        }
        if let hint = hintText, !hint.isEmpty {
            hintLabel.text = hint
            hintLabel.isHidden = false
        } else {
            hintLabel.isHidden = true
        }

        rebuildActionButtons()
        actionsStack.isHidden = actions.isEmpty
        applyTheme(currentTheme)

        modalToken &+= 1
        let token = modalToken
        isHidden = false
        alpha = 0.0
        cardView.alpha = 0.0
        cardView.transform = CGAffineTransform(scaleX: 0.88, y: 0.88).translatedBy(x: 0, y: 8)

        UIView.animate(
            withDuration: 0.28,
            delay: 0,
            usingSpringWithDamping: 0.86,
            initialSpringVelocity: 0.18,
            options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]
        ) {
            guard self.modalToken == token else { return }
            self.alpha = 1.0
            self.cardView.alpha = 1.0
            self.cardView.transform = .identity
        }
    }

    private func rebuildActionButtons() {
        for btn in actionButtons {
            actionsStack.removeArrangedSubview(btn)
            btn.removeFromSuperview()
        }
        actionButtons.removeAll()
        tileIconViews.removeAll()
        tileTitleLabels.removeAll()

        let hasIconTiles = !hasListPicker && actions.count == 2 && actions.contains(where: { $0.iconKind != nil })
        let useHorizontal = (actions.count == 2 && !hasListPicker)
        actionsStack.axis = useHorizontal ? .horizontal : .vertical
        actionsStack.distribution = useHorizontal ? .fillEqually : .fill
        actionsStack.spacing = hasIconTiles ? 10 : (useHorizontal ? 8 : 6)

        let btnHeight: CGFloat = hasIconTiles ? 58 : (useHorizontal ? 31 : 29)
        for (idx, action) in actions.enumerated() {
            let btn = UIButton(type: .system)
            btn.tag = idx
            btn.isUserInteractionEnabled = false
            btn.layer.cornerRadius = hasIconTiles ? 10 : 8
            btn.layer.borderWidth = 1.0
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.heightAnchor.constraint(equalToConstant: btnHeight).isActive = true
            btn.addTarget(self, action: #selector(handleActionButtonTap(_:)), for: .touchUpInside)

            if hasIconTiles, let iconKind = action.iconKind {
                let innerStack = UIStackView()
                innerStack.axis = .vertical
                innerStack.alignment = .center
                innerStack.spacing = 5
                innerStack.isUserInteractionEnabled = false
                innerStack.translatesAutoresizingMaskIntoConstraints = false

                let iconView = UIImageView(image: makeModalTileIcon(kind: iconKind, size: CGSize(width: 22, height: 22)))
                iconView.contentMode = .scaleAspectFit
                iconView.translatesAutoresizingMaskIntoConstraints = false
                iconView.widthAnchor.constraint(equalToConstant: 22).isActive = true
                iconView.heightAnchor.constraint(equalToConstant: 22).isActive = true

                let lbl = UILabel()
                lbl.text = action.title
                lbl.font = UIFont.systemFont(ofSize: 12.0, weight: .semibold)
                lbl.textAlignment = .center
                lbl.numberOfLines = 1
                lbl.lineBreakMode = .byTruncatingTail

                innerStack.addArrangedSubview(iconView)
                innerStack.addArrangedSubview(lbl)
                btn.addSubview(innerStack)
                NSLayoutConstraint.activate([
                    innerStack.centerXAnchor.constraint(equalTo: btn.centerXAnchor),
                    innerStack.centerYAnchor.constraint(equalTo: btn.centerYAnchor),
                    innerStack.leadingAnchor.constraint(greaterThanOrEqualTo: btn.leadingAnchor, constant: 8),
                    innerStack.trailingAnchor.constraint(lessThanOrEqualTo: btn.trailingAnchor, constant: -8)
                ])
                tileIconViews.append(iconView)
                tileTitleLabels.append(lbl)
            } else {
                btn.setTitle(action.title, for: .normal)
                btn.titleLabel?.font = UIFont.systemFont(ofSize: 12.5, weight: action.style == .cancel ? .semibold : .bold)
            }

            actionsStack.addArrangedSubview(btn)
            actionButtons.append(btn)
        }
    }

    private func makeModalTileIcon(kind: IPodLCDModalAction.IconKind, size: CGSize) -> UIImage? {
        UIGraphicsBeginImageContextWithOptions(size, false, 0)
        defer { UIGraphicsEndImageContext() }
        guard let ctx = UIGraphicsGetCurrentContext() else { return nil }
        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.setLineWidth(1.85)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        let w = size.width
        let h = size.height
        switch kind {
        case .download:
            // Clean arrow down into tray
            ctx.move(to: CGPoint(x: w * 0.50, y: h * 0.14))
            ctx.addLine(to: CGPoint(x: w * 0.50, y: h * 0.62))
            ctx.move(to: CGPoint(x: w * 0.30, y: h * 0.44))
            ctx.addLine(to: CGPoint(x: w * 0.50, y: h * 0.64))
            ctx.addLine(to: CGPoint(x: w * 0.70, y: h * 0.44))
            ctx.strokePath()

            ctx.move(to: CGPoint(x: w * 0.18, y: h * 0.66))
            ctx.addLine(to: CGPoint(x: w * 0.18, y: h * 0.82))
            ctx.addLine(to: CGPoint(x: w * 0.82, y: h * 0.82))
            ctx.addLine(to: CGPoint(x: w * 0.82, y: h * 0.66))
            ctx.strokePath()

        case .cancelDownload:
            // Circle with crisp X inside
            let circleRect = CGRect(x: w * 0.14, y: h * 0.14, width: w * 0.72, height: h * 0.72)
            ctx.strokeEllipse(in: circleRect)
            ctx.move(to: CGPoint(x: w * 0.36, y: h * 0.36))
            ctx.addLine(to: CGPoint(x: w * 0.64, y: h * 0.64))
            ctx.move(to: CGPoint(x: w * 0.64, y: h * 0.36))
            ctx.addLine(to: CGPoint(x: w * 0.36, y: h * 0.64))
            ctx.strokePath()

        case .speaker:
            ctx.move(to: CGPoint(x: w * 0.18, y: h * 0.36))
            ctx.addLine(to: CGPoint(x: w * 0.36, y: h * 0.36))
            ctx.addLine(to: CGPoint(x: w * 0.56, y: h * 0.20))
            ctx.addLine(to: CGPoint(x: w * 0.56, y: h * 0.80))
            ctx.addLine(to: CGPoint(x: w * 0.36, y: h * 0.64))
            ctx.addLine(to: CGPoint(x: w * 0.18, y: h * 0.64))
            ctx.closePath()
            ctx.strokePath()
            ctx.addArc(center: CGPoint(x: w * 0.56, y: h * 0.50), radius: w * 0.16, startAngle: -0.75, endAngle: 0.75, clockwise: false)
            ctx.strokePath()
            ctx.addArc(center: CGPoint(x: w * 0.56, y: h * 0.50), radius: w * 0.28, startAngle: -0.75, endAngle: 0.75, clockwise: false)
            ctx.strokePath()

        case .headphones:
            ctx.addArc(center: CGPoint(x: w * 0.50, y: h * 0.50), radius: w * 0.30, startAngle: .pi, endAngle: 0, clockwise: false)
            ctx.strokePath()
            ctx.stroke(CGRect(x: w * 0.14, y: h * 0.50, width: w * 0.15, height: h * 0.30))
            ctx.stroke(CGRect(x: w * 0.71, y: h * 0.50, width: w * 0.15, height: h * 0.30))

        case .trash:
            // Clean minimalist bin
            ctx.move(to: CGPoint(x: w * 0.20, y: h * 0.26))
            ctx.addLine(to: CGPoint(x: w * 0.80, y: h * 0.26))
            ctx.move(to: CGPoint(x: w * 0.38, y: h * 0.26))
            ctx.addLine(to: CGPoint(x: w * 0.41, y: h * 0.15))
            ctx.addLine(to: CGPoint(x: w * 0.59, y: h * 0.15))
            ctx.addLine(to: CGPoint(x: w * 0.62, y: h * 0.26))
            ctx.strokePath()

            ctx.move(to: CGPoint(x: w * 0.28, y: h * 0.26))
            ctx.addLine(to: CGPoint(x: w * 0.32, y: h * 0.84))
            ctx.addLine(to: CGPoint(x: w * 0.68, y: h * 0.84))
            ctx.addLine(to: CGPoint(x: w * 0.72, y: h * 0.26))
            ctx.strokePath()

            ctx.move(to: CGPoint(x: w * 0.43, y: h * 0.40))
            ctx.addLine(to: CGPoint(x: w * 0.44, y: h * 0.70))
            ctx.move(to: CGPoint(x: w * 0.57, y: h * 0.40))
            ctx.addLine(to: CGPoint(x: w * 0.56, y: h * 0.70))
            ctx.strokePath()
        }

        return UIGraphicsGetImageFromCurrentImageContext()?.withRenderingMode(.alwaysTemplate)
    }

    private func styleActionButtons() {
        let destructiveRed = UIColor(red: 0.84, green: 0.24, blue: 0.26, alpha: 1.0)
        let isTileLayout = !tileTitleLabels.isEmpty && tileTitleLabels.count == actionButtons.count
        for (idx, btn) in actionButtons.enumerated() where actions.indices.contains(idx) {
            let action = actions[idx]
            let isFocused = !hasListPicker && (idx == focusedActionIndex)

            if isTileLayout {
                let neutralBg: UIColor
                switch currentTheme {
                case .obsidian:  neutralBg = UIColor(white: 1.0, alpha: 0.13)
                case .sandstone: neutralBg = currentTheme.highlightTop.withAlphaComponent(0.11)
                case .glacier:   neutralBg = UIColor(white: 0.0, alpha: 0.06)
                }

                let activeBg: UIColor
                let restingIconColor: UIColor
                let focusedFgColor: UIColor
                switch action.style {
                case .destructive:
                    activeBg = destructiveRed
                    restingIconColor = destructiveRed
                    focusedFgColor = .white
                case .primary:
                    activeBg = currentTheme.highlightTop
                    restingIconColor = currentTheme.highlightTop
                    focusedFgColor = currentTheme.onHighlightTextColor
                case .cancel:
                    activeBg = currentTheme.highlightTop.withAlphaComponent(0.85)
                    restingIconColor = currentTheme.primaryText
                    focusedFgColor = currentTheme.onHighlightTextColor
                }

                btn.backgroundColor = isFocused ? activeBg : neutralBg
                let fgColor: UIColor = isFocused ? focusedFgColor : restingIconColor
                let txtColor: UIColor = isFocused ? focusedFgColor : (action.style == .destructive ? destructiveRed : currentTheme.primaryText)
                tileIconViews[idx].tintColor = fgColor
                tileTitleLabels[idx].textColor = txtColor
                tileTitleLabels[idx].font = UIFont.systemFont(ofSize: 12.0, weight: isFocused ? .bold : .semibold)

                if isFocused {
                    let ringColor: UIColor = (currentTheme == .obsidian)
                        ? UIColor(white: 1.0, alpha: 0.55)
                        : (action.style == .destructive ? destructiveRed.withAlphaComponent(0.70) : currentTheme.highlightBottom.withAlphaComponent(0.65))
                    btn.layer.borderColor = ringColor.cgColor
                    btn.layer.borderWidth = 1.4
                } else {
                    btn.layer.borderColor = UIColor(white: currentTheme == .obsidian ? 1.0 : 0.0, alpha: 0.08).cgColor
                    btn.layer.borderWidth = 0.8
                }
                continue
            }

            switch action.style {
            case .cancel:
                let neutralBg: UIColor
                switch currentTheme {
                case .obsidian:  neutralBg = UIColor(white: 1.0, alpha: 0.20)
                case .sandstone: neutralBg = currentTheme.highlightTop.withAlphaComponent(0.13)
                case .glacier:   neutralBg = UIColor(white: 0.0, alpha: 0.07)
                }
                btn.backgroundColor = neutralBg
                btn.setTitleColor(currentTheme.primaryText, for: .normal)
            case .primary:
                btn.backgroundColor = currentTheme.highlightTop
                btn.setTitleColor(currentTheme.onHighlightTextColor, for: .normal)
            case .destructive:
                btn.backgroundColor = destructiveRed
                btn.setTitleColor(.white, for: .normal)
            }

            if isFocused {
                let ringColor: UIColor = (currentTheme == .obsidian) ? UIColor(white: 1.0, alpha: 0.55) : currentTheme.highlightBottom.withAlphaComponent(0.65)
                btn.layer.borderColor = ringColor.cgColor
                btn.layer.borderWidth = 1.4
            } else {
                btn.layer.borderColor = UIColor.clear.cgColor
                btn.layer.borderWidth = 0.0
            }
        }
    }

    func moveSelection(by steps: Int) {
        if hasListPicker && !listItems.isEmpty {
            let next = min(max(0, selectedListIndex + steps), listItems.count - 1)
            if next != selectedListIndex {
                selectedListIndex = next
                listTableView.reloadData()
                listTableView.scrollToRow(at: IndexPath(row: selectedListIndex, section: 0), at: .none, animated: true)
            }
            return
        }
        guard !actions.isEmpty else { return }
        let next = min(max(0, focusedActionIndex + steps), actions.count - 1)
        if next != focusedActionIndex {
            focusedActionIndex = next
            styleActionButtons()
        }
    }

    func stepHorizontally(by steps: Int) {
        guard !hasListPicker, !actions.isEmpty else { return }
        moveSelection(by: steps)
    }

    func triggerFocusedAction() {
        if hasListPicker && listItems.indices.contains(selectedListIndex) {
            let picked = selectedListIndex
            let callback = onListItemSelected
            dismiss(animated: true) {
                callback?(picked)
            }
            return
        }
        if actions.isEmpty, let wheelConfirm = onWheelConfirmHandler {
            dismiss(animated: true) {
                wheelConfirm()
            }
            return
        }
        guard actions.indices.contains(focusedActionIndex) else { return }
        executeAction(at: focusedActionIndex)
    }

    func dismiss(animated: Bool = true, notifyCancel: Bool = false, completion: (() -> Void)? = nil) {
        guard !isHidden else {
            completion?()
            return
        }
        let cancelCb = notifyCancel ? onCancelHandler : nil
        onListItemSelected = nil
        onKeyboardSubmitHandler = nil
        onWheelConfirmHandler = nil
        onCancelHandler = nil
        actions.removeAll()
        listItems.removeAll()
        textField.resignFirstResponder()
        modalToken &+= 1
        let token = modalToken

        // Trigger cancel callback immediately so underlying artwork restores in sync with modal dismissal
        cancelCb?()

        let finish = {
            guard self.modalToken == token else { return }
            self.isHidden = true
            self.cardView.transform = .identity
            completion?()
        }

        if animated {
            UIView.animate(
                withDuration: 0.20,
                delay: 0,
                options: [.curveEaseIn, .beginFromCurrentState],
                animations: {
                    self.alpha = 0.0
                    self.cardView.alpha = 0.0
                    self.cardView.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
                },
                completion: { _ in
                    finish()
                }
            )
        } else {
            alpha = 0.0
            finish()
        }
    }

    @objc private func handleActionButtonTap(_ sender: UIButton) {
        executeAction(at: sender.tag)
    }

    private func executeAction(at index: Int) {
        guard actions.indices.contains(index) else { return }
        let action = actions[index]
        if action.style == .cancel && action.handler == nil {
            dismiss(animated: true, notifyCancel: true)
            return
        }
        let inputText = hasTextField ? textField.text : nil
        dismiss(animated: true) {
            action.handler?(inputText)
        }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if let submit = onKeyboardSubmitHandler {
            let inputText = textField.text
            dismiss(animated: true) {
                submit(inputText)
            }
            return true
        }
        if let primaryIdx = actions.firstIndex(where: { $0.style == .primary }) {
            executeAction(at: primaryIdx)
        } else if !actions.isEmpty {
            executeAction(at: focusedActionIndex)
        }
        return true
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return listItems.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "ModalListCell", for: indexPath)
        cell.selectionStyle = .none
        cell.textLabel?.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        cell.textLabel?.text = listItems[indexPath.row]
        if indexPath.row == selectedListIndex {
            cell.backgroundColor = currentTheme.highlightTop
            cell.textLabel?.textColor = currentTheme.onHighlightTextColor
        } else {
            cell.backgroundColor = .clear
            cell.textLabel?.textColor = currentTheme.primaryText
        }
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard listItems.indices.contains(indexPath.row) else { return }
        let picked = indexPath.row
        let callback = onListItemSelected
        dismiss(animated: true) {
            callback?(picked)
        }
    }
}

final class IPodCDDiscView: UIView {
    private let spinnerContainer = UIView()
    private let discTextureView = UIImageView()
    private let centerArtworkView = UIImageView()
    private let spindleHoleView = UIView()
    private var isSpinningActive = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        isUserInteractionEnabled = false

        spinnerContainer.backgroundColor = .clear
        spinnerContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(spinnerContainer)

        discTextureView.contentMode = .scaleAspectFit
        discTextureView.image = makeDarkGrayGroovedCDImage(diameter: 114)
        discTextureView.translatesAutoresizingMaskIntoConstraints = false
        spinnerContainer.addSubview(discTextureView)

        centerArtworkView.contentMode = .scaleAspectFill
        centerArtworkView.clipsToBounds = true
        centerArtworkView.layer.cornerRadius = 22
        centerArtworkView.layer.borderWidth = 1.4
        centerArtworkView.layer.borderColor = UIColor(white: 0.34, alpha: 0.95).cgColor
        centerArtworkView.backgroundColor = UIColor(white: 0.24, alpha: 1.0)
        centerArtworkView.translatesAutoresizingMaskIntoConstraints = false
        spinnerContainer.addSubview(centerArtworkView)

        spindleHoleView.backgroundColor = UIColor(white: 0.08, alpha: 1.0)
        spindleHoleView.layer.cornerRadius = 6
        spindleHoleView.layer.borderWidth = 1.2
        spindleHoleView.layer.borderColor = UIColor(white: 0.48, alpha: 0.90).cgColor
        spindleHoleView.translatesAutoresizingMaskIntoConstraints = false
        spinnerContainer.addSubview(spindleHoleView)

        NSLayoutConstraint.activate([
            spinnerContainer.topAnchor.constraint(equalTo: topAnchor),
            spinnerContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
            spinnerContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            spinnerContainer.trailingAnchor.constraint(equalTo: trailingAnchor),

            discTextureView.topAnchor.constraint(equalTo: spinnerContainer.topAnchor),
            discTextureView.bottomAnchor.constraint(equalTo: spinnerContainer.bottomAnchor),
            discTextureView.leadingAnchor.constraint(equalTo: spinnerContainer.leadingAnchor),
            discTextureView.trailingAnchor.constraint(equalTo: spinnerContainer.trailingAnchor),

            centerArtworkView.centerXAnchor.constraint(equalTo: spinnerContainer.centerXAnchor),
            centerArtworkView.centerYAnchor.constraint(equalTo: spinnerContainer.centerYAnchor),
            centerArtworkView.widthAnchor.constraint(equalToConstant: 44),
            centerArtworkView.heightAnchor.constraint(equalToConstant: 44),

            spindleHoleView.centerXAnchor.constraint(equalTo: spinnerContainer.centerXAnchor),
            spindleHoleView.centerYAnchor.constraint(equalTo: spinnerContainer.centerYAnchor),
            spindleHoleView.widthAnchor.constraint(equalToConstant: 12),
            spindleHoleView.heightAnchor.constraint(equalToConstant: 12)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func updateArtwork(_ image: UIImage?) {
        centerArtworkView.image = image
    }

    func setSpinning(_ running: Bool) {
        let animKey = "ipod_cd_spin"
        let layer = spinnerContainer.layer
        if running {
            if layer.animation(forKey: animKey) == nil {
                let anim = CABasicAnimation(keyPath: "transform.rotation.z")
                anim.fromValue = 0.0
                anim.toValue = CGFloat.pi * 2.0
                anim.duration = 7.5
                anim.repeatCount = .infinity
                anim.isRemovedOnCompletion = false
                layer.speed = 1.0
                layer.timeOffset = 0.0
                layer.beginTime = 0.0
                layer.add(anim, forKey: animKey)
            } else if layer.speed == 0.0 {
                let pausedTime = layer.timeOffset
                layer.speed = 1.0
                layer.timeOffset = 0.0
                layer.beginTime = 0.0
                let timeSincePause = layer.convertTime(CACurrentMediaTime(), from: nil) - pausedTime
                layer.beginTime = timeSincePause
            }
            isSpinningActive = true
        } else {
            guard isSpinningActive || layer.speed != 0.0 else { return }
            if layer.animation(forKey: animKey) != nil && layer.speed > 0.0 {
                let pausedTime = layer.convertTime(CACurrentMediaTime(), from: nil)
                layer.speed = 0.0
                layer.timeOffset = pausedTime
            }
            isSpinningActive = false
        }
    }

    func resetRotation() {
        spinnerContainer.layer.removeAnimation(forKey: "ipod_cd_spin")
        spinnerContainer.layer.speed = 1.0
        spinnerContainer.layer.timeOffset = 0.0
        spinnerContainer.layer.beginTime = 0.0
        isSpinningActive = false
    }

    private func makeDarkGrayGroovedCDImage(diameter: CGFloat) -> UIImage? {
        let size = CGSize(width: diameter, height: diameter)
        UIGraphicsBeginImageContextWithOptions(size, false, 0)
        defer { UIGraphicsEndImageContext() }
        guard let ctx = UIGraphicsGetCurrentContext() else { return nil }

        let center = CGPoint(x: size.width / 2.0, y: size.height / 2.0)
        let outerRadius = min(size.width, size.height) / 2.0 - 1.0
        let outerRect = CGRect(
            x: center.x - outerRadius,
            y: center.y - outerRadius,
            width: outerRadius * 2.0,
            height: outerRadius * 2.0
        )

        // Base dark slate-gray disc visible against black Obsidian LCD as well as light themes
        ctx.addEllipse(in: outerRect)
        ctx.clip()

        let bgColors = [
            UIColor(white: 0.21, alpha: 1.0).cgColor,
            UIColor(white: 0.14, alpha: 1.0).cgColor,
            UIColor(white: 0.20, alpha: 1.0).cgColor
        ] as CFArray
        if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: bgColors, locations: [0.0, 0.55, 1.0]) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: 0, y: 0),
                end: CGPoint(x: size.width, y: size.height),
                options: []
            )
        }

        // Subtle diagonal sheen wedges so disc rotation is unmistakable
        for startDeg in [CGFloat(22), CGFloat(202)] {
            let path = UIBezierPath()
            path.move(to: center)
            path.addArc(
                withCenter: center,
                radius: outerRadius,
                startAngle: startDeg * .pi / 180.0,
                endAngle: (startDeg + 34.0) * .pi / 180.0,
                clockwise: true
            )
            path.close()
            UIColor(white: 1.0, alpha: 0.09).setFill()
            path.fill()
        }

        // Lighter concentric pressed music grooves
        let minGrooveRadius: CGFloat = 25.0
        let maxGrooveRadius: CGFloat = outerRadius - 2.0
        var r = minGrooveRadius
        var idx = 0
        while r <= maxGrooveRadius {
            let groovePath = UIBezierPath(
                arcCenter: center,
                radius: r,
                startAngle: 0,
                endAngle: .pi * 2.0,
                clockwise: true
            )
            let isBrightTrackGap = (idx % 4 == 0)
            groovePath.lineWidth = isBrightTrackGap ? 0.9 : 0.65
            let grooveColor = isBrightTrackGap
                ? UIColor(white: 0.52, alpha: 0.55)
                : UIColor(white: 0.37, alpha: 0.48)
            grooveColor.setStroke()
            groovePath.stroke()
            r += 2.1
            idx += 1
        }

        // Outer metallic gray edge rim
        let rim = UIBezierPath(arcCenter: center, radius: outerRadius - 0.5, startAngle: 0, endAngle: .pi * 2.0, clockwise: true)
        rim.lineWidth = 1.2
        UIColor(white: 0.44, alpha: 0.85).setStroke()
        rim.stroke()

        // Inner clamping ring around the center artwork
        let innerRing = UIBezierPath(arcCenter: center, radius: 23.5, startAngle: 0, endAngle: .pi * 2.0, clockwise: true)
        innerRing.lineWidth = 1.4
        UIColor(white: 0.40, alpha: 0.90).setStroke()
        innerRing.stroke()

        return UIGraphicsGetImageFromCurrentImageContext()
    }
}

private final class IPodColorSwatchCell: UICollectionViewCell {
    private let ringView = UIView()
    private let swatchView = UIView()
    private let swatchGradient = CAGradientLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false

        ringView.layer.cornerRadius = 13.5
        ringView.layer.borderWidth = 2.0
        ringView.layer.borderColor = UIColor.clear.cgColor
        ringView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(ringView)

        swatchView.layer.cornerRadius = 10.5
        swatchView.clipsToBounds = true
        swatchView.translatesAutoresizingMaskIntoConstraints = false
        swatchGradient.startPoint = CGPoint(x: 0, y: 0)
        swatchGradient.endPoint = CGPoint(x: 1, y: 1)
        swatchView.layer.insertSublayer(swatchGradient, at: 0)
        contentView.addSubview(swatchView)

        NSLayoutConstraint.activate([
            ringView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            ringView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            ringView.widthAnchor.constraint(equalToConstant: 27),
            ringView.heightAnchor.constraint(equalToConstant: 27),

            swatchView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            swatchView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            swatchView.widthAnchor.constraint(equalToConstant: 21),
            swatchView.heightAnchor.constraint(equalToConstant: 21)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        swatchGradient.frame = swatchView.bounds
        CATransaction.commit()
    }

    func configure(preset: IPodPlaylistColorPreset, isFocused: Bool, ringColor: UIColor) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        swatchGradient.colors = [preset.topColor.cgColor, preset.bottomColor.cgColor]
        swatchGradient.frame = swatchView.bounds
        CATransaction.commit()

        ringView.layer.borderColor = isFocused ? ringColor.cgColor : UIColor.clear.cgColor
        let targetScale: CGFloat = isFocused ? 1.10 : 1.0
        transform = CGAffineTransform(scaleX: targetScale, y: targetScale)
    }
}

final class IPodPlaylistCoverModalView: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    private enum FocusTarget: Equatable {
        case name
        case artwork
        case color(Int)
    }

    private let cardView = UIView()
    private let previewArtworkView = UIImageView()
    private let playlistNameBox = UIView()
    private let playlistNameLabel = UILabel()
    private var colorCollectionView: UICollectionView!

    private var presets: [IPodPlaylistColorPreset] = IPodMusicLibrary.colorPresets
    private var currentTheme: IPodColorTheme = .obsidian
    private var selectedColorIndex: Int = 0
    private var focusTarget: FocusTarget = .color(0)
    private var onSelectColor: ((IPodPlaylistColorPreset) -> Void)?
    private var onPickPhoto: (() -> Void)?
    private var onRenamePlaylist: (() -> Void)?
    private var onCloseHandler: (() -> Void)?
    private var modalToken: Int = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        alpha = 0.0
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupUI() {
        isUserInteractionEnabled = false
        cardView.layer.cornerRadius = 12
        cardView.layer.borderWidth = 1.0
        cardView.layer.shadowColor = UIColor.black.cgColor
        cardView.layer.shadowOpacity = 0.34
        cardView.layer.shadowRadius = 14
        cardView.layer.shadowOffset = CGSize(width: 0, height: 6)
        cardView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(cardView)

        previewArtworkView.contentMode = .scaleAspectFill
        previewArtworkView.clipsToBounds = true
        previewArtworkView.layer.cornerRadius = 8
        previewArtworkView.layer.borderWidth = 1.0
        previewArtworkView.isUserInteractionEnabled = false
        previewArtworkView.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(previewArtworkView)

        playlistNameBox.layer.cornerRadius = 6
        playlistNameBox.layer.borderWidth = 0
        playlistNameBox.backgroundColor = .clear
        playlistNameBox.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(playlistNameBox)

        playlistNameLabel.font = UIFont.systemFont(ofSize: 12, weight: .bold)
        playlistNameLabel.textAlignment = .center
        playlistNameLabel.numberOfLines = 2
        playlistNameLabel.lineBreakMode = .byTruncatingTail
        playlistNameLabel.translatesAutoresizingMaskIntoConstraints = false
        playlistNameBox.addSubview(playlistNameLabel)

        let flow = UICollectionViewFlowLayout()
        flow.scrollDirection = .vertical
        flow.itemSize = CGSize(width: 27, height: 27)
        flow.minimumInteritemSpacing = 6
        flow.minimumLineSpacing = 7
        flow.sectionInset = UIEdgeInsets(top: 3, left: 4, bottom: 3, right: 4)

        colorCollectionView = UICollectionView(frame: .zero, collectionViewLayout: flow)
        colorCollectionView.dataSource = self
        colorCollectionView.delegate = self
        colorCollectionView.isUserInteractionEnabled = false
        colorCollectionView.register(IPodColorSwatchCell.self, forCellWithReuseIdentifier: "SwatchCell")
        colorCollectionView.backgroundColor = .clear
        colorCollectionView.showsVerticalScrollIndicator = true
        colorCollectionView.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(colorCollectionView)

        NSLayoutConstraint.activate([
            cardView.centerXAnchor.constraint(equalTo: centerXAnchor),
            cardView.centerYAnchor.constraint(equalTo: centerYAnchor),
            cardView.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
            cardView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),

            previewArtworkView.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 12),
            previewArtworkView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 14),
            previewArtworkView.widthAnchor.constraint(equalToConstant: 106),
            previewArtworkView.heightAnchor.constraint(equalToConstant: 106),

            playlistNameBox.topAnchor.constraint(equalTo: previewArtworkView.bottomAnchor, constant: 5),
            playlistNameBox.leadingAnchor.constraint(equalTo: previewArtworkView.leadingAnchor),
            playlistNameBox.trailingAnchor.constraint(equalTo: previewArtworkView.trailingAnchor),
            playlistNameBox.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -10),

            playlistNameLabel.topAnchor.constraint(equalTo: playlistNameBox.topAnchor, constant: 2),
            playlistNameLabel.bottomAnchor.constraint(equalTo: playlistNameBox.bottomAnchor, constant: -2),
            playlistNameLabel.leadingAnchor.constraint(equalTo: playlistNameBox.leadingAnchor, constant: 4),
            playlistNameLabel.trailingAnchor.constraint(equalTo: playlistNameBox.trailingAnchor, constant: -4),

            colorCollectionView.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 12),
            colorCollectionView.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -12),
            colorCollectionView.leadingAnchor.constraint(equalTo: previewArtworkView.trailingAnchor, constant: 10),
            colorCollectionView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12),
            colorCollectionView.widthAnchor.constraint(equalToConstant: 136),
            {
                let h = colorCollectionView.heightAnchor.constraint(equalToConstant: 135)
                h.priority = .defaultHigh
                return h
            }()
        ])
    }

    func applyTheme(_ theme: IPodColorTheme) {
        currentTheme = theme
        backgroundColor = UIColor.black.withAlphaComponent(theme == .obsidian ? 0.56 : 0.34)
        switch theme {
        case .obsidian:
            cardView.backgroundColor = UIColor(red: 0.11, green: 0.11, blue: 0.14, alpha: 0.97)
            cardView.layer.borderColor = UIColor(white: 1.0, alpha: 0.16).cgColor
        case .sandstone:
            cardView.backgroundColor = UIColor(red: 0.98, green: 0.95, blue: 0.88, alpha: 0.98)
            cardView.layer.borderColor = theme.highlightTop.withAlphaComponent(0.32).cgColor
        case .glacier:
            cardView.backgroundColor = UIColor(white: 0.99, alpha: 0.98)
            cardView.layer.borderColor = UIColor(white: 0.0, alpha: 0.12).cgColor
        }
        playlistNameLabel.textColor = theme.primaryText
        updateSelectionFocusUI(scrollToColor: false, reloadAll: true)
    }

    func present(
        playlistName: String,
        artwork: UIImage?,
        onSelectColor: @escaping (IPodPlaylistColorPreset) -> Void,
        onPickPhoto: @escaping () -> Void,
        onRenamePlaylist: @escaping () -> Void,
        onClose: (() -> Void)? = nil
    ) {
        self.onSelectColor = onSelectColor
        self.onPickPhoto = onPickPhoto
        self.onRenamePlaylist = onRenamePlaylist
        self.onCloseHandler = onClose
        self.selectedColorIndex = 0
        self.focusTarget = .color(0)
        self.playlistNameLabel.text = playlistName
        self.previewArtworkView.image = artwork
        applyTheme(currentTheme)
        colorCollectionView.reloadData()
        colorCollectionView.setContentOffset(.zero, animated: false)

        modalToken &+= 1
        let token = modalToken
        isHidden = false
        alpha = 0.0
        cardView.alpha = 0.0
        cardView.transform = CGAffineTransform(scaleX: 0.88, y: 0.88).translatedBy(x: 0, y: 8)

        UIView.animate(
            withDuration: 0.28,
            delay: 0,
            usingSpringWithDamping: 0.86,
            initialSpringVelocity: 0.18,
            options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]
        ) {
            guard self.modalToken == token else { return }
            self.alpha = 1.0
            self.cardView.alpha = 1.0
            self.cardView.transform = .identity
        }
    }

    func updatePreviewArtwork(_ image: UIImage?) {
        UIView.transition(
            with: previewArtworkView,
            duration: 0.18,
            options: [.transitionCrossDissolve, .beginFromCurrentState]
        ) {
            self.previewArtworkView.image = image
        }
    }

    func updatePlaylistName(_ name: String, artwork: UIImage?) {
        playlistNameLabel.text = name
        if let artwork = artwork {
            updatePreviewArtwork(artwork)
        }
    }

    func moveSelection(by steps: Int) {
        guard !presets.isEmpty else { return }
        let currentPos: Int
        switch focusTarget {
        case .name:          currentPos = -2
        case .artwork:       currentPos = -1
        case .color(let i):  currentPos = i
        }
        let nextPos = min(max(-2, currentPos + steps), presets.count - 1)
        guard nextPos != currentPos else { return }

        if nextPos == -2 {
            focusTarget = .name
        } else if nextPos == -1 {
            focusTarget = .artwork
        } else {
            selectedColorIndex = nextPos
            focusTarget = .color(nextPos)
        }
        let isColorFocused: Bool = {
            if case .color = focusTarget { return true }
            return false
        }()
        updateSelectionFocusUI(scrollToColor: isColorFocused)
    }

    func triggerSelect() {
        switch focusTarget {
        case .name:
            UIView.animate(withDuration: 0.08, animations: {
                self.playlistNameBox.transform = CGAffineTransform(scaleX: 0.95, y: 0.95)
            }, completion: { _ in
                UIView.animate(withDuration: 0.16, delay: 0, options: [.curveEaseOut]) {
                    self.playlistNameBox.transform = .identity
                }
            })
            onRenamePlaylist?()
        case .artwork:
            UIView.animate(withDuration: 0.08, animations: {
                self.previewArtworkView.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
            }, completion: { _ in
                UIView.animate(withDuration: 0.16, delay: 0, options: [.curveEaseOut]) {
                    self.previewArtworkView.transform = .identity
                }
            })
            onPickPhoto?()
        case .color(let idx):
            guard presets.indices.contains(idx) else { return }
            onSelectColor?(presets[idx])
        }
    }

    private func updateSelectionFocusUI(scrollToColor: Bool, reloadAll: Bool = false) {
        let focusRingColor: UIColor = currentTheme.usesWhiteObsidianDefaultAccent ? .white : currentTheme.highlightBottom
        if focusTarget == .artwork {
            previewArtworkView.layer.borderWidth = 2.4
            previewArtworkView.layer.borderColor = focusRingColor.cgColor
        } else {
            previewArtworkView.layer.borderWidth = 1.0
            switch currentTheme {
            case .obsidian:
                previewArtworkView.layer.borderColor = UIColor(white: 1.0, alpha: 0.18).cgColor
            case .sandstone:
                previewArtworkView.layer.borderColor = currentTheme.highlightTop.withAlphaComponent(0.28).cgColor
            case .glacier:
                previewArtworkView.layer.borderColor = UIColor(white: 0.0, alpha: 0.12).cgColor
            }
        }

        if focusTarget == .name {
            playlistNameBox.layer.borderWidth = 1.8
            playlistNameBox.layer.borderColor = focusRingColor.cgColor
            playlistNameBox.backgroundColor = focusRingColor.withAlphaComponent(0.14)
        } else {
            playlistNameBox.layer.borderWidth = 0.0
            playlistNameBox.layer.borderColor = UIColor.clear.cgColor
            playlistNameBox.backgroundColor = .clear
        }

        if reloadAll {
            colorCollectionView.reloadData()
        }

        if scrollToColor, presets.indices.contains(selectedColorIndex) {
            colorCollectionView.layoutIfNeeded()
            let ip = IndexPath(item: selectedColorIndex, section: 0)
            if let attrs = colorCollectionView.collectionViewLayout.layoutAttributesForItem(at: ip) {
                let visibleH = colorCollectionView.bounds.height
                let maxOffsetY = max(0, colorCollectionView.contentSize.height - visibleH)
                if visibleH > 0 {
                    let currentY = colorCollectionView.contentOffset.y
                    let topEdge = attrs.frame.minY - 3.0
                    let bottomEdge = attrs.frame.maxY + 3.0
                    var targetY = currentY
                    if topEdge < currentY {
                        targetY = topEdge
                    } else if bottomEdge > currentY + visibleH {
                        targetY = bottomEdge - visibleH
                    }
                    targetY = min(max(0, targetY), maxOffsetY)
                    if abs(targetY - currentY) > 0.5 {
                        colorCollectionView.setContentOffset(CGPoint(x: 0, y: targetY), animated: false)
                        colorCollectionView.layoutIfNeeded()
                    }
                }
            }
        }

        if !reloadAll {
            for visibleCell in colorCollectionView.visibleCells {
                guard let swatchCell = visibleCell as? IPodColorSwatchCell,
                      let ip = colorCollectionView.indexPath(for: swatchCell),
                      presets.indices.contains(ip.item) else { continue }
                swatchCell.configure(
                    preset: presets[ip.item],
                    isFocused: focusTarget == .color(ip.item),
                    ringColor: focusRingColor
                )
            }
        }
    }

    func dismiss(animated: Bool = true) {
        guard !isHidden else { return }
        let closeCb = onCloseHandler
        modalToken &+= 1
        let token = modalToken
        let finish = {
            guard self.modalToken == token else { return }
            self.isHidden = true
            self.cardView.transform = .identity
            self.onSelectColor = nil
            self.onPickPhoto = nil
            self.onRenamePlaylist = nil
            self.onCloseHandler = nil
            closeCb?()
        }
        if animated {
            UIView.animate(
                withDuration: 0.20,
                delay: 0,
                options: [.curveEaseIn, .beginFromCurrentState],
                animations: {
                    self.alpha = 0.0
                    self.cardView.alpha = 0.0
                    self.cardView.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
                },
                completion: { _ in
                    finish()
                }
            )
        } else {
            alpha = 0.0
            finish()
        }
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        return presets.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "SwatchCell", for: indexPath) as! IPodColorSwatchCell
        let ringColor: UIColor = currentTheme.usesWhiteObsidianDefaultAccent ? .white : currentTheme.highlightBottom
        cell.configure(
            preset: presets[indexPath.item],
            isFocused: focusTarget == .color(indexPath.item),
            ringColor: ringColor
        )
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard presets.indices.contains(indexPath.item) else { return }
        selectedColorIndex = indexPath.item
        focusTarget = .color(indexPath.item)
        updateSelectionFocusUI(scrollToColor: false)
        onSelectColor?(presets[selectedColorIndex])
    }
}

private final class IPodTintPresetRowCell: UITableViewCell {
    private let rowCard = UIView()
    private let dotView = UIView()
    private let titleLabel = UILabel()
    private let trailingBadgeLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear

        rowCard.layer.cornerRadius = 6
        rowCard.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(rowCard)

        dotView.layer.cornerRadius = 6
        dotView.layer.borderWidth = 0.9
        dotView.translatesAutoresizingMaskIntoConstraints = false
        rowCard.addSubview(dotView)

        titleLabel.font = UIFont.systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        rowCard.addSubview(titleLabel)

        trailingBadgeLabel.font = UIFont.systemFont(ofSize: 12.5, weight: .bold)
        trailingBadgeLabel.textAlignment = .right
        trailingBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        rowCard.addSubview(trailingBadgeLabel)

        NSLayoutConstraint.activate([
            rowCard.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 1.5),
            rowCard.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -1.5),
            rowCard.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 4),
            rowCard.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -4),

            dotView.leadingAnchor.constraint(equalTo: rowCard.leadingAnchor, constant: 8),
            dotView.centerYAnchor.constraint(equalTo: rowCard.centerYAnchor),
            dotView.widthAnchor.constraint(equalToConstant: 12),
            dotView.heightAnchor.constraint(equalToConstant: 12),

            titleLabel.leadingAnchor.constraint(equalTo: dotView.trailingAnchor, constant: 8),
            titleLabel.centerYAnchor.constraint(equalTo: rowCard.centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingBadgeLabel.leadingAnchor, constant: -6),

            trailingBadgeLabel.trailingAnchor.constraint(equalTo: rowCard.trailingAnchor, constant: -8),
            trailingBadgeLabel.centerYAnchor.constraint(equalTo: rowCard.centerYAnchor),
            trailingBadgeLabel.widthAnchor.constraint(equalToConstant: 18)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(
        name: String,
        dotColor: UIColor,
        isFocused: Bool,
        isActiveSaved: Bool,
        isSubmenuRow: Bool,
        theme: IPodColorTheme
    ) {
        titleLabel.text = name
        dotView.backgroundColor = dotColor
        if isFocused {
            rowCard.backgroundColor = theme.highlightTop
            let fg = theme.onHighlightTextColor
            titleLabel.textColor = fg
            trailingBadgeLabel.textColor = fg
            dotView.layer.borderColor = fg.withAlphaComponent(0.65).cgColor
        } else {
            rowCard.backgroundColor = .clear
            titleLabel.textColor = theme.primaryText
            trailingBadgeLabel.textColor = isActiveSaved ? (theme.usesWhiteObsidianDefaultAccent ? .white : theme.highlightTop) : theme.secondaryText
            dotView.layer.borderColor = (theme == .obsidian ? UIColor(white: 1.0, alpha: 0.35) : UIColor(white: 0.0, alpha: 0.25)).cgColor
        }
        if isSubmenuRow {
            trailingBadgeLabel.text = isActiveSaved ? "✓" : "›"
        } else {
            trailingBadgeLabel.text = isActiveSaved ? "✓" : ""
        }
    }
}

private final class IPodHSBSliderRowView: UIView {
    private let nameLabel = UILabel()
    private let valueLabel = UILabel()
    private let trackView = UIView()
    private let trackGradient = CAGradientLayer()
    private let knobView = UIView()
    private var knobLeadingConstraint: NSLayoutConstraint!
    private var currentValue: CGFloat = 0.5

    var onInteractiveValueChanged: ((CGFloat) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 7
        layer.borderWidth = 1.0

        nameLabel.font = UIFont.systemFont(ofSize: 10.5, weight: .bold)
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(nameLabel)

        valueLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .bold)
        valueLabel.textAlignment = .right
        valueLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(valueLabel)

        trackView.layer.cornerRadius = 4
        trackView.clipsToBounds = true
        trackView.isUserInteractionEnabled = false
        trackView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(trackView)

        trackGradient.startPoint = CGPoint(x: 0.0, y: 0.5)
        trackGradient.endPoint = CGPoint(x: 1.0, y: 0.5)
        trackView.layer.addSublayer(trackGradient)

        knobView.layer.cornerRadius = 6
        knobView.layer.borderWidth = 1.6
        knobView.layer.shadowColor = UIColor.black.cgColor
        knobView.layer.shadowOpacity = 0.30
        knobView.layer.shadowRadius = 2
        knobView.layer.shadowOffset = CGSize(width: 0, height: 1)
        knobView.isUserInteractionEnabled = false
        knobView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(knobView)

        knobLeadingConstraint = knobView.centerXAnchor.constraint(equalTo: trackView.leadingAnchor, constant: 0)

        NSLayoutConstraint.activate([
            nameLabel.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            nameLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),

            valueLabel.centerYAnchor.constraint(equalTo: nameLabel.centerYAnchor),
            valueLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),

            trackView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            trackView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            trackView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
            trackView.heightAnchor.constraint(equalToConstant: 8),

            knobView.centerYAnchor.constraint(equalTo: trackView.centerYAnchor),
            knobView.widthAnchor.constraint(equalToConstant: 12),
            knobView.heightAnchor.constraint(equalToConstant: 12),
            knobLeadingConstraint
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trackGradient.frame = trackView.bounds
        knobLeadingConstraint.constant = trackView.bounds.width * currentValue
        CATransaction.commit()
    }

    func configure(
        title: String,
        valueText: String,
        normalizedValue: CGFloat,
        gradientColors: [UIColor],
        knobColor: UIColor,
        isFocused: Bool,
        isEditing: Bool,
        theme: IPodColorTheme
    ) {
        nameLabel.text = title
        valueLabel.text = valueText
        currentValue = min(max(normalizedValue, 0.0), 1.0)
        trackGradient.colors = gradientColors.map { $0.cgColor }
        knobView.backgroundColor = knobColor

        if isEditing {
            backgroundColor = theme.highlightTop.withAlphaComponent(theme == .obsidian ? 0.24 : 0.16)
            layer.borderColor = (theme.usesWhiteObsidianDefaultAccent ? UIColor.white : theme.highlightTop).cgColor
            layer.borderWidth = 1.6
            nameLabel.textColor = theme.primaryText
            valueLabel.textColor = theme.usesWhiteObsidianDefaultAccent ? .white : theme.highlightTop
            knobView.layer.borderColor = UIColor.white.cgColor
            knobView.transform = CGAffineTransform(scaleX: 1.15, y: 1.15)
        } else if isFocused {
            backgroundColor = (theme == .obsidian ? UIColor(white: 1.0, alpha: 0.10) : UIColor(white: 0.0, alpha: 0.07))
            layer.borderColor = theme.highlightTop.withAlphaComponent(0.75).cgColor
            layer.borderWidth = 1.2
            nameLabel.textColor = theme.primaryText
            valueLabel.textColor = theme.primaryText
            knobView.layer.borderColor = UIColor.white.cgColor
            knobView.transform = .identity
        } else {
            backgroundColor = (theme == .obsidian ? UIColor(white: 1.0, alpha: 0.04) : UIColor(white: 0.0, alpha: 0.03))
            layer.borderColor = UIColor(white: theme == .obsidian ? 1.0 : 0.0, alpha: 0.10).cgColor
            layer.borderWidth = 0.8
            nameLabel.textColor = theme.secondaryText
            valueLabel.textColor = theme.secondaryText
            knobView.layer.borderColor = UIColor(white: 1.0, alpha: 0.88).cgColor
            knobView.transform = .identity
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        knobLeadingConstraint.constant = trackView.bounds.width * currentValue
        CATransaction.commit()
    }
}

final class IPodTintPickerModalView: UIView, UITableViewDataSource, UITableViewDelegate {
    private enum Mode {
        case presets
        case customHSB
    }

    private let cardView = UIView()
    private let rootStack = UIStackView()
    private let headerRow = UIView()
    private let titleLabel = UILabel()
    private let previewPill = UIView()
    private let previewDot = UIView()
    private let previewLabel = UILabel()

    private let presetsTableView = UITableView()

    private let customContainer = UIStackView()
    private let hueSliderRow = IPodHSBSliderRowView()
    private let satSliderRow = IPodHSBSliderRowView()
    private let briSliderRow = IPodHSBSliderRowView()
    private let customActionsRow = UIStackView()
    private let applyButton = UIButton(type: .system)

    private var presets: [IPodTintPreset] = IPodTintPreset.allPresets
    private var currentTheme: IPodColorTheme = .obsidian
    private var mode: Mode = .presets
    private var presetFocusIndex: Int = 0
    private var targetPresetsOffsetY: CGFloat = 0
    private var customFocusRow: Int = 0 // 0=Hue, 1=Sat, 2=Bri, 3=Apply
    private var isEditingCustomSlider: Bool = false

    private var draftHue: CGFloat = 0.60
    private var draftSaturation: CGFloat = 0.74
    private var draftBrightness: CGFloat = 0.92
    private var initialSavedTintId: String = "follow_theme"
    private var initialSavedH: CGFloat = 0.60
    private var initialSavedS: CGFloat = 0.74
    private var initialSavedB: CGFloat = 0.92

    private var onSelectPresetHandler: ((String) -> Void)?
    private var onPreviewCustomHandler: ((CGFloat, CGFloat, CGFloat) -> Void)?
    private var onCommitCustomHandler: ((CGFloat, CGFloat, CGFloat) -> Void)?
    private var onRestorePreviewHandler: ((String, CGFloat, CGFloat, CGFloat) -> Void)?
    private var onCancelHandler: (() -> Void)?
    private var modalToken: Int = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        alpha = 0.0
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupUI() {
        isUserInteractionEnabled = false
        cardView.layer.cornerRadius = 11
        cardView.layer.borderWidth = 1.0
        cardView.layer.shadowColor = UIColor.black.cgColor
        cardView.layer.shadowOpacity = 0.34
        cardView.layer.shadowRadius = 14
        cardView.layer.shadowOffset = CGSize(width: 0, height: 6)
        cardView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(cardView)

        rootStack.axis = .vertical
        rootStack.spacing = 7
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(rootStack)

        headerRow.translatesAutoresizingMaskIntoConstraints = false
        headerRow.heightAnchor.constraint(equalToConstant: 22).isActive = true

        titleLabel.text = "Tint Color"
        titleLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .bold)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(titleLabel)

        previewPill.layer.cornerRadius = 9
        previewPill.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(previewPill)

        previewDot.layer.cornerRadius = 4.5
        previewDot.layer.borderWidth = 0.8
        previewDot.translatesAutoresizingMaskIntoConstraints = false
        previewPill.addSubview(previewDot)

        previewLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 10.0, weight: .bold)
        previewLabel.translatesAutoresizingMaskIntoConstraints = false
        previewPill.addSubview(previewLabel)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor, constant: 2),
            titleLabel.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),

            previewPill.trailingAnchor.constraint(equalTo: headerRow.trailingAnchor, constant: -2),
            previewPill.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),
            previewPill.heightAnchor.constraint(equalToConstant: 18),
            previewPill.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 6),

            previewDot.leadingAnchor.constraint(equalTo: previewPill.leadingAnchor, constant: 6),
            previewDot.centerYAnchor.constraint(equalTo: previewPill.centerYAnchor),
            previewDot.widthAnchor.constraint(equalToConstant: 9),
            previewDot.heightAnchor.constraint(equalToConstant: 9),

            previewLabel.leadingAnchor.constraint(equalTo: previewDot.trailingAnchor, constant: 5),
            previewLabel.trailingAnchor.constraint(equalTo: previewPill.trailingAnchor, constant: -7),
            previewLabel.centerYAnchor.constraint(equalTo: previewPill.centerYAnchor)
        ])
        rootStack.addArrangedSubview(headerRow)

        presetsTableView.dataSource = self
        presetsTableView.delegate = self
        presetsTableView.isUserInteractionEnabled = false
        presetsTableView.register(IPodTintPresetRowCell.self, forCellReuseIdentifier: "TintPresetCell")
        presetsTableView.rowHeight = 27
        presetsTableView.estimatedRowHeight = 0
        presetsTableView.estimatedSectionHeaderHeight = 0
        presetsTableView.estimatedSectionFooterHeight = 0
        presetsTableView.separatorStyle = .none
        presetsTableView.layer.cornerRadius = 7
        presetsTableView.layer.borderWidth = 0.8
        presetsTableView.showsVerticalScrollIndicator = true
        presetsTableView.translatesAutoresizingMaskIntoConstraints = false
        presetsTableView.heightAnchor.constraint(equalToConstant: 135).isActive = true
        rootStack.addArrangedSubview(presetsTableView)

        customContainer.axis = .vertical
        customContainer.spacing = 6
        customContainer.isHidden = true
        customContainer.isUserInteractionEnabled = false
        customContainer.translatesAutoresizingMaskIntoConstraints = false

        for slider in [hueSliderRow, satSliderRow, briSliderRow] {
            slider.isUserInteractionEnabled = false
            slider.translatesAutoresizingMaskIntoConstraints = false
            slider.heightAnchor.constraint(equalToConstant: 28).isActive = true
            customContainer.addArrangedSubview(slider)
        }

        customActionsRow.axis = .horizontal
        customActionsRow.distribution = .fillEqually
        customActionsRow.spacing = 7
        customActionsRow.translatesAutoresizingMaskIntoConstraints = false
        customActionsRow.heightAnchor.constraint(equalToConstant: 26).isActive = true

        applyButton.setTitle("Apply", for: .normal)
        applyButton.titleLabel?.font = UIFont.systemFont(ofSize: 12.0, weight: .bold)
        applyButton.layer.cornerRadius = 7
        applyButton.isUserInteractionEnabled = false
        applyButton.addTarget(self, action: #selector(didTapApplyButton), for: .touchUpInside)

        customActionsRow.addArrangedSubview(applyButton)
        customContainer.addArrangedSubview(customActionsRow)
        rootStack.addArrangedSubview(customContainer)

        NSLayoutConstraint.activate([
            cardView.centerXAnchor.constraint(equalTo: centerXAnchor),
            cardView.centerYAnchor.constraint(equalTo: centerYAnchor),
            cardView.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
            cardView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            {
                let c = cardView.widthAnchor.constraint(equalToConstant: 274)
                c.priority = .defaultHigh
                return c
            }(),
            rootStack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 10),
            rootStack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -10),
            rootStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 10),
            rootStack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -10)
        ])
    }

    func present(
        theme: IPodColorTheme,
        onSelectPreset: @escaping (String) -> Void,
        onPreviewCustom: @escaping (CGFloat, CGFloat, CGFloat) -> Void,
        onCommitCustom: @escaping (CGFloat, CGFloat, CGFloat) -> Void,
        onRestorePreview: @escaping (String, CGFloat, CGFloat, CGFloat) -> Void,
        onCancel: (() -> Void)? = nil
    ) {
        currentTheme = theme
        let prefs = IPodAppearancePreferences.shared
        initialSavedTintId = prefs.tintId
        initialSavedH = prefs.customHue
        initialSavedS = prefs.customSaturation
        initialSavedB = prefs.customBrightness

        draftHue = prefs.customHue
        draftSaturation = prefs.customSaturation
        draftBrightness = prefs.customBrightness

        onSelectPresetHandler = onSelectPreset
        onPreviewCustomHandler = onPreviewCustom
        onCommitCustomHandler = onCommitCustom
        onRestorePreviewHandler = onRestorePreview
        onCancelHandler = onCancel

        mode = .presets
        isEditingCustomSlider = false
        customFocusRow = 0
        if initialSavedTintId == "custom" {
            presetFocusIndex = presets.count
        } else if let idx = presets.firstIndex(where: { $0.id == initialSavedTintId }) {
            presetFocusIndex = idx
        } else {
            presetFocusIndex = 0
        }

        syncModeVisibility()
        applyTheme(theme)
        layoutIfNeeded()
        presetsTableView.reloadData()
        presetsTableView.layoutIfNeeded()
        alignPresetsScrollToSelection(animated: false, centerRow: true)

        modalToken &+= 1
        let token = modalToken
        isHidden = false
        alpha = 0.0
        cardView.alpha = 0.0
        cardView.transform = CGAffineTransform(scaleX: 0.88, y: 0.88).translatedBy(x: 0, y: 8)
        UIView.animate(
            withDuration: 0.25,
            delay: 0,
            usingSpringWithDamping: 0.86,
            initialSpringVelocity: 0.18,
            options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]
        ) {
            guard self.modalToken == token else { return }
            self.alpha = 1.0
            self.cardView.alpha = 1.0
            self.cardView.transform = .identity
        }
    }

    func applyTheme(_ theme: IPodColorTheme) {
        currentTheme = theme
        backgroundColor = UIColor.black.withAlphaComponent(theme == .obsidian ? 0.56 : 0.34)
        switch theme {
        case .obsidian:
            cardView.backgroundColor = UIColor(red: 0.11, green: 0.11, blue: 0.14, alpha: 0.97)
            cardView.layer.borderColor = UIColor(white: 1.0, alpha: 0.16).cgColor
            presetsTableView.backgroundColor = UIColor(white: 1.0, alpha: 0.05)
            presetsTableView.layer.borderColor = UIColor(white: 1.0, alpha: 0.12).cgColor
            previewPill.backgroundColor = UIColor(white: 1.0, alpha: 0.10)
        case .sandstone:
            cardView.backgroundColor = UIColor(red: 0.98, green: 0.95, blue: 0.88, alpha: 0.98)
            cardView.layer.borderColor = theme.highlightTop.withAlphaComponent(0.32).cgColor
            presetsTableView.backgroundColor = UIColor(red: 0.94, green: 0.89, blue: 0.80, alpha: 0.78)
            presetsTableView.layer.borderColor = theme.highlightTop.withAlphaComponent(0.24).cgColor
            previewPill.backgroundColor = theme.highlightTop.withAlphaComponent(0.12)
        case .glacier:
            cardView.backgroundColor = UIColor(white: 0.99, alpha: 0.98)
            cardView.layer.borderColor = UIColor(white: 0.0, alpha: 0.12).cgColor
            presetsTableView.backgroundColor = UIColor(white: 0.95, alpha: 1.0)
            presetsTableView.layer.borderColor = UIColor(white: 0.0, alpha: 0.10).cgColor
            previewPill.backgroundColor = UIColor(white: 0.0, alpha: 0.06)
        }
        titleLabel.textColor = theme.primaryText
        previewLabel.textColor = theme.primaryText
        previewDot.layer.borderColor = (theme == .obsidian ? UIColor(white: 1.0, alpha: 0.40) : UIColor(white: 0.0, alpha: 0.25)).cgColor

        updateHeaderPreview()
        if mode == .presets {
            presetsTableView.reloadData()
        } else {
            refreshCustomControls()
        }
    }

    private func syncModeVisibility() {
        let isCustom = (mode == .customHSB)
        presetsTableView.isHidden = isCustom
        customContainer.isHidden = !isCustom
        titleLabel.text = isCustom ? "Custom Tint" : "Tint Color"
        updateHeaderPreview()
    }

    private func updateHeaderPreview() {
        if mode == .customHSB {
            let color = UIColor(hue: draftHue, saturation: draftSaturation, brightness: draftBrightness, alpha: 1.0)
            previewDot.backgroundColor = color
            let deg = min(360, max(0, Int(round(draftHue * 360.0))))
            let satPct = Int(round(draftSaturation * 100.0))
            let briPct = Int(round(draftBrightness * 100.0))
            previewLabel.text = "\(deg)°  \(satPct)%  \(briPct)%"
        } else {
            if presetFocusIndex < presets.count {
                let p = presets[presetFocusIndex]
                previewDot.backgroundColor = p.color ?? currentTheme.defaultHighlightColors.top
                previewLabel.text = p.name
            } else {
                previewDot.backgroundColor = UIColor(hue: draftHue, saturation: draftSaturation, brightness: draftBrightness, alpha: 1.0)
                previewLabel.text = "Custom"
            }
        }
    }

    private func refreshCustomControls() {
        updateHeaderPreview()
        let activeColor = UIColor(hue: draftHue, saturation: draftSaturation, brightness: draftBrightness, alpha: 1.0)

        let hueSpectrum: [UIColor] = stride(from: 0.0, through: 1.0, by: 1.0 / 6.0).map {
            UIColor(hue: CGFloat($0), saturation: 0.90, brightness: 0.95, alpha: 1.0)
        }
        let hueDeg = min(360, max(0, Int(round(draftHue * 360.0))))
        hueSliderRow.configure(
            title: "Hue",
            valueText: "\(hueDeg)°",
            normalizedValue: draftHue,
            gradientColors: hueSpectrum,
            knobColor: UIColor(hue: draftHue, saturation: 0.92, brightness: 0.95, alpha: 1.0),
            isFocused: customFocusRow == 0,
            isEditing: isEditingCustomSlider && customFocusRow == 0,
            theme: currentTheme
        )

        let satStart = UIColor(hue: draftHue, saturation: 0.0, brightness: draftBrightness, alpha: 1.0)
        let satEnd = UIColor(hue: draftHue, saturation: 1.0, brightness: draftBrightness, alpha: 1.0)
        satSliderRow.configure(
            title: "Saturation",
            valueText: "\(Int(round(draftSaturation * 100.0)))%",
            normalizedValue: draftSaturation,
            gradientColors: [satStart, satEnd],
            knobColor: activeColor,
            isFocused: customFocusRow == 1,
            isEditing: isEditingCustomSlider && customFocusRow == 1,
            theme: currentTheme
        )

        let briNorm = min(max((draftBrightness - 0.15) / 0.85, 0.0), 1.0)
        let briStart = UIColor(hue: draftHue, saturation: draftSaturation, brightness: 0.15, alpha: 1.0)
        let briEnd = UIColor(hue: draftHue, saturation: draftSaturation, brightness: 1.0, alpha: 1.0)
        briSliderRow.configure(
            title: "Brightness",
            valueText: "\(Int(round(draftBrightness * 100.0)))%",
            normalizedValue: briNorm,
            gradientColors: [briStart, briEnd],
            knobColor: activeColor,
            isFocused: customFocusRow == 2,
            isEditing: isEditingCustomSlider && customFocusRow == 2,
            theme: currentTheme
        )

        let focusRingColor: UIColor = currentTheme.usesWhiteObsidianDefaultAccent ? .white : currentTheme.highlightBottom

        applyButton.backgroundColor = currentTheme.highlightTop
        applyButton.setTitleColor(currentTheme.onHighlightTextColor, for: .normal)
        applyButton.layer.borderColor = (customFocusRow == 3 ? focusRingColor : UIColor.clear).cgColor
        applyButton.layer.borderWidth = (customFocusRow == 3) ? 1.6 : 0.0
    }

    private func notifyCustomLivePreview() {
        onPreviewCustomHandler?(draftHue, draftSaturation, draftBrightness)
        refreshCustomControls()
    }

    private func configurePresetCell(_ cell: IPodTintPresetRowCell, at row: Int) {
        if row < presets.count {
            let p = presets[row]
            cell.configure(
                name: p.name,
                dotColor: p.color ?? currentTheme.defaultHighlightColors.top,
                isFocused: row == presetFocusIndex,
                isActiveSaved: initialSavedTintId == p.id,
                isSubmenuRow: false,
                theme: currentTheme
            )
        } else {
            cell.configure(
                name: "Custom...",
                dotColor: UIColor(hue: draftHue, saturation: draftSaturation, brightness: draftBrightness, alpha: 1.0),
                isFocused: row == presetFocusIndex,
                isActiveSaved: initialSavedTintId == "custom",
                isSubmenuRow: true,
                theme: currentTheme
            )
        }
    }

    private func reconfigureVisiblePresetCells() {
        for visibleCell in presetsTableView.visibleCells {
            guard let ip = presetsTableView.indexPath(for: visibleCell),
                  let rowCell = visibleCell as? IPodTintPresetRowCell else { continue }
            configurePresetCell(rowCell, at: ip.row)
        }
    }

    private func alignPresetsScrollToSelection(animated: Bool, centerRow: Bool = false) {
        let totalRows = presets.count + 1
        guard totalRows > 0 else { return }
        let rowH = presetsTableView.rowHeight > 0 ? presetsTableView.rowHeight : 27.0
        let visH = presetsTableView.bounds.height > 10 ? presetsTableView.bounds.height : 135.0
        let contentH = CGFloat(totalRows) * rowH
        let maxY = max(0, contentH - visH)
        let rowTop = CGFloat(presetFocusIndex) * rowH
        let rowBottom = rowTop + rowH

        let curY = animated ? targetPresetsOffsetY : presetsTableView.contentOffset.y
        var nextY: CGFloat? = nil
        if centerRow {
            nextY = min(max(0, rowTop - (visH - rowH) * 0.5), maxY)
        } else if rowTop < curY - 0.5 {
            nextY = max(0, rowTop)
        } else if rowBottom > curY + visH + 0.5 {
            nextY = min(maxY, rowBottom - visH)
        } else if curY > maxY + 0.5 {
            nextY = maxY
        }

        if let targetY = nextY {
            targetPresetsOffsetY = targetY
            if animated {
                UIView.animate(
                    withDuration: 0.13,
                    delay: 0,
                    options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState],
                    animations: {
                        self.presetsTableView.contentOffset = CGPoint(x: 0, y: targetY)
                    },
                    completion: { _ in
                        self.reconfigureVisiblePresetCells()
                    }
                )
            } else {
                presetsTableView.contentOffset = CGPoint(x: 0, y: targetY)
                reconfigureVisiblePresetCells()
            }
        } else if !animated {
            targetPresetsOffsetY = min(max(0, presetsTableView.contentOffset.y), maxY)
        }
    }

    func moveSelection(by steps: Int) {
        if mode == .presets {
            let maxIdx = presets.count
            let next = min(max(0, presetFocusIndex + steps), maxIdx)
            if next != presetFocusIndex {
                presetFocusIndex = next
                updateHeaderPreview()
                reconfigureVisiblePresetCells()
                alignPresetsScrollToSelection(animated: true)
            }
            return
        }

        if isEditingCustomSlider {
            switch customFocusRow {
            case 0:
                draftHue = min(max(draftHue + CGFloat(steps) * 0.025, 0.0), 1.0)
            case 1:
                draftSaturation = min(max(draftSaturation + CGFloat(steps) * 0.04, 0.0), 1.0)
            case 2:
                draftBrightness = min(max(draftBrightness + CGFloat(steps) * 0.04, 0.15), 1.0)
            default:
                break
            }
            notifyCustomLivePreview()
            return
        }

        let nextRow = min(max(0, customFocusRow + steps), 3)
        if nextRow != customFocusRow {
            customFocusRow = nextRow
            refreshCustomControls()
        }
    }

    func triggerSelect() {
        if mode == .presets {
            if presetFocusIndex < presets.count {
                let pickedId = presets[presetFocusIndex].id
                let cb = onSelectPresetHandler
                dismiss(animated: true, restorePreview: false) {
                    cb?(pickedId)
                }
            } else {
                mode = .customHSB
                customFocusRow = 0
                isEditingCustomSlider = false
                syncModeVisibility()
                notifyCustomLivePreview()
            }
            return
        }

        switch customFocusRow {
        case 0, 1, 2:
            isEditingCustomSlider.toggle()
            refreshCustomControls()
        case 3:
            didTapApplyButton()
        default:
            break
        }
    }

    func stepHorizontally(by steps: Int) {
        guard mode == .customHSB, isEditingCustomSlider else { return }
        moveSelection(by: steps)
    }

    func handleMenuPress() {
        if mode == .customHSB {
            if isEditingCustomSlider {
                isEditingCustomSlider = false
                refreshCustomControls()
                return
            }
            returnToPresetsFromCustom()
            return
        }
        dismiss(animated: true, restorePreview: true, notifyCancel: true)
    }

    private func returnToPresetsFromCustom() {
        isEditingCustomSlider = false
        mode = .presets
        onRestorePreviewHandler?(initialSavedTintId, initialSavedH, initialSavedS, initialSavedB)
        syncModeVisibility()
        presetsTableView.reloadData()
    }

    @objc private func didTapApplyButton() {
        let h = draftHue
        let s = draftSaturation
        let b = draftBrightness
        let cb = onCommitCustomHandler
        dismiss(animated: true, restorePreview: false) {
            cb?(h, s, b)
        }
    }

    func dismiss(animated: Bool = true, restorePreview: Bool = true, notifyCancel: Bool = false, completion: (() -> Void)? = nil) {
        guard !isHidden else {
            completion?()
            return
        }
        if restorePreview {
            onRestorePreviewHandler?(initialSavedTintId, initialSavedH, initialSavedS, initialSavedB)
        }
        let cancelCb = notifyCancel ? onCancelHandler : nil
        onSelectPresetHandler = nil
        onPreviewCustomHandler = nil
        onCommitCustomHandler = nil
        onRestorePreviewHandler = nil
        onCancelHandler = nil

        modalToken &+= 1
        let token = modalToken
        cancelCb?()

        let finish = {
            guard self.modalToken == token else { return }
            self.isHidden = true
            self.cardView.transform = .identity
            completion?()
        }

        if animated {
            UIView.animate(
                withDuration: 0.20,
                delay: 0,
                options: [.curveEaseIn, .beginFromCurrentState],
                animations: {
                    self.alpha = 0.0
                    self.cardView.alpha = 0.0
                    self.cardView.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
                },
                completion: { _ in finish() }
            )
        } else {
            alpha = 0.0
            finish()
        }
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return presets.count + 1
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "TintPresetCell", for: indexPath) as! IPodTintPresetRowCell
        configurePresetCell(cell, at: indexPath.row)
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard (0...presets.count).contains(indexPath.row) else { return }
        presetFocusIndex = indexPath.row
        triggerSelect()
    }
}

private enum IPodStatusWiFiState {
    case off
    case connected
    case noInternet
    case cellular
}

private final class IPodStatusWiFiView: UIView {
    private let fanLayer = CAShapeLayer()
    private let fanMaskLayer = CAShapeLayer()
    private let exclamationLayer = CAShapeLayer()
    private let cellularLayer = CAShapeLayer()

    var wifiState: IPodStatusWiFiState = .off {
        didSet {
            if oldValue != wifiState {
                updateAppearance()
            }
        }
    }

    var iconColor: UIColor = .white {
        didSet {
            fanLayer.fillColor = iconColor.cgColor
            fanLayer.strokeColor = iconColor.cgColor
            exclamationLayer.fillColor = iconColor.cgColor
            cellularLayer.fillColor = iconColor.cgColor
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear

        fanLayer.lineWidth = 1.4
        fanLayer.lineJoin = .round
        fanLayer.lineCap = .round
        layer.addSublayer(fanLayer)

        fanMaskLayer.fillRule = .evenOdd

        exclamationLayer.fillColor = iconColor.cgColor
        layer.addSublayer(exclamationLayer)

        cellularLayer.fillColor = iconColor.cgColor
        cellularLayer.isHidden = true
        layer.addSublayer(cellularLayer)

        updateAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        rebuildPaths()
    }

    private func rebuildPaths() {
        let w = bounds.width
        let h = bounds.height
        guard w > 4, h > 4 else { return }

        let apex = CGPoint(x: w * 0.46, y: h * 0.86)
        let radius = min(w, h) * 0.72
        let startAngle = -CGFloat.pi * 0.74
        let endAngle = -CGFloat.pi * 0.26

        let fanPath = UIBezierPath()
        fanPath.move(to: apex)
        fanPath.addArc(withCenter: apex, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: true)
        fanPath.close()
        fanLayer.frame = bounds
        fanLayer.path = fanPath.cgPath

        // Punch out a crisp transparent gap around the bottom-right exclamation mark
        let cutoutRect = CGRect(x: w - 4.2, y: h - 7.0, width: 4.2, height: 7.0)
        let maskPath = UIBezierPath(rect: bounds)
        maskPath.append(UIBezierPath(roundedRect: cutoutRect, cornerRadius: 1.5))
        fanMaskLayer.frame = bounds
        fanMaskLayer.path = maskPath.cgPath

        let exclPath = UIBezierPath()
        let stemRect = CGRect(x: w - 2.5, y: h - 6.0, width: 1.3, height: 3.1)
        exclPath.append(UIBezierPath(roundedRect: stemRect, cornerRadius: 0.65))
        let dotRect = CGRect(x: w - 2.55, y: h - 2.05, width: 1.4, height: 1.4)
        exclPath.append(UIBezierPath(ovalIn: dotRect))
        exclamationLayer.frame = bounds
        exclamationLayer.path = exclPath.cgPath

        let barsPath = UIBezierPath()
        let barW: CGFloat = 2.0
        let gap: CGFloat = 1.4
        let startX: CGFloat = max(0.0, (w - (4.0 * barW + 3.0 * gap)) * 0.5)
        let heights: [CGFloat] = [0.34, 0.54, 0.74, 0.94]
        for (i, frac) in heights.enumerated() {
            let bh = max(2.2, h * frac)
            let bx = startX + CGFloat(i) * (barW + gap)
            let by = h - bh - 0.5
            barsPath.append(UIBezierPath(roundedRect: CGRect(x: bx, y: by, width: barW, height: bh), cornerRadius: 0.7))
        }
        cellularLayer.frame = bounds
        cellularLayer.path = barsPath.cgPath
    }

    private func updateAppearance() {
        switch wifiState {
        case .off:
            isHidden = true
            fanLayer.isHidden = true
            fanLayer.mask = nil
            exclamationLayer.isHidden = true
            cellularLayer.isHidden = true
        case .connected:
            isHidden = false
            fanLayer.isHidden = false
            fanLayer.mask = nil
            exclamationLayer.isHidden = true
            cellularLayer.isHidden = true
        case .noInternet:
            isHidden = false
            fanLayer.isHidden = false
            fanLayer.mask = fanMaskLayer
            exclamationLayer.isHidden = false
            cellularLayer.isHidden = true
        case .cellular:
            isHidden = false
            fanLayer.isHidden = true
            fanLayer.mask = nil
            exclamationLayer.isHidden = true
            cellularLayer.isHidden = false
        }
    }
}

private final class IPodStatusAudioOutputView: UIView {
    private let shapeLayer = CAShapeLayer()
    var isSpeaker: Bool = false {
        didSet {
            if oldValue != isSpeaker {
                rebuildPath()
            }
        }
    }
    var iconColor: UIColor = .white {
        didSet {
            shapeLayer.strokeColor = iconColor.cgColor
            shapeLayer.fillColor = UIColor.clear.cgColor
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        shapeLayer.lineWidth = 1.25
        shapeLayer.lineCap = .round
        shapeLayer.lineJoin = .round
        shapeLayer.strokeColor = iconColor.cgColor
        shapeLayer.fillColor = UIColor.clear.cgColor
        layer.addSublayer(shapeLayer)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        shapeLayer.frame = bounds
        rebuildPath()
    }

    private func rebuildPath() {
        let w = bounds.width
        let h = bounds.height
        guard w > 3, h > 3 else { return }
        let path = UIBezierPath()
        if isSpeaker {
            path.move(to: CGPoint(x: w * 0.10, y: h * 0.36))
            path.addLine(to: CGPoint(x: w * 0.32, y: h * 0.36))
            path.addLine(to: CGPoint(x: w * 0.54, y: h * 0.16))
            path.addLine(to: CGPoint(x: w * 0.54, y: h * 0.84))
            path.addLine(to: CGPoint(x: w * 0.32, y: h * 0.64))
            path.addLine(to: CGPoint(x: w * 0.10, y: h * 0.64))
            path.close()
            path.move(to: CGPoint(x: w * 0.72, y: h * 0.32))
            path.addArc(withCenter: CGPoint(x: w * 0.56, y: h * 0.50), radius: w * 0.22, startAngle: -0.75, endAngle: 0.75, clockwise: true)
            path.move(to: CGPoint(x: w * 0.86, y: h * 0.18))
            path.addArc(withCenter: CGPoint(x: w * 0.56, y: h * 0.50), radius: w * 0.39, startAngle: -0.75, endAngle: 0.75, clockwise: true)
        } else {
            path.addArc(withCenter: CGPoint(x: w * 0.50, y: h * 0.52), radius: w * 0.34, startAngle: .pi, endAngle: 0, clockwise: true)
            path.append(UIBezierPath(roundedRect: CGRect(x: w * 0.08, y: h * 0.52, width: w * 0.20, height: h * 0.36), cornerRadius: 0.9))
            path.append(UIBezierPath(roundedRect: CGRect(x: w * 0.72, y: h * 0.52, width: w * 0.20, height: h * 0.36), cornerRadius: 0.9))
        }
        shapeLayer.path = path.cgPath
    }
}

private final class IPodStatusPlayStateView: UIView {
    private let playLayer = CAShapeLayer()
    private let pauseLayer = CAShapeLayer()

    var isPlayingState: Bool = false {
        didSet {
            if oldValue != isPlayingState {
                updateVisibility()
            }
        }
    }

    var iconColor: UIColor = .white {
        didSet {
            playLayer.fillColor = iconColor.cgColor
            playLayer.strokeColor = iconColor.cgColor
            pauseLayer.fillColor = iconColor.cgColor
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear

        playLayer.lineWidth = 1.1
        playLayer.lineJoin = .round
        playLayer.lineCap = .round
        layer.addSublayer(playLayer)

        layer.addSublayer(pauseLayer)
        updateVisibility()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        rebuildPaths()
    }

    private func rebuildPaths() {
        let w = bounds.width
        let h = bounds.height
        guard w > 4, h > 4 else { return }

        // Play triangle matching Pause visual height inside fixed container width
        let playPath = UIBezierPath()
        let padX: CGFloat = 1.0
        let padY: CGFloat = 1.2
        playPath.move(to: CGPoint(x: padX, y: padY))
        playPath.addLine(to: CGPoint(x: w - padX, y: h * 0.5))
        playPath.addLine(to: CGPoint(x: padX, y: h - padY))
        playPath.close()
        playLayer.frame = bounds
        playLayer.path = playPath.cgPath

        // Pause two bars with tight 1.4pt gap centered horizontally
        let barW: CGFloat = 2.3
        let gap: CGFloat = 1.4
        let totalW = barW * 2.0 + gap
        let startX = (w - totalW) * 0.5
        let barY: CGFloat = 0.8
        let barH = h - barY * 2.0
        let pausePath = UIBezierPath(
            roundedRect: CGRect(x: startX, y: barY, width: barW, height: barH),
            cornerRadius: 0.7
        )
        pausePath.append(UIBezierPath(
            roundedRect: CGRect(x: startX + barW + gap, y: barY, width: barW, height: barH),
            cornerRadius: 0.7
        ))
        pauseLayer.frame = bounds
        pauseLayer.path = pausePath.cgPath
    }

    private func updateVisibility() {
        playLayer.isHidden = !isPlayingState
        pauseLayer.isHidden = isPlayingState
    }
}

private final class IPodCircularBatteryView: UIView {
    private let trackLayer = CAShapeLayer()
    private let ringLayer = CAShapeLayer()
    private let percentLabel = UILabel()
    private let boltImageView = UIImageView()
    private var currentPercent: CGFloat = 0.85
    private var currentPercentInt: Int = 85
    private var isChargingActive: Bool = false
    private var hasConfiguredInitialLevel = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear

        trackLayer.fillColor = nil
        trackLayer.lineWidth = 2.0
        trackLayer.lineCap = .round
        layer.addSublayer(trackLayer)

        ringLayer.fillColor = nil
        ringLayer.lineWidth = 2.0
        ringLayer.lineCap = .round
        ringLayer.strokeEnd = 1.0
        layer.addSublayer(ringLayer)

        percentLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 5.4, weight: .bold)
        percentLabel.textAlignment = .center
        percentLabel.adjustsFontSizeToFitWidth = true
        percentLabel.minimumScaleFactor = 0.60
        percentLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(percentLabel)

        boltImageView.image = Self.makeChargingBoltIcon(size: CGSize(width: 8.5, height: 9.5))
        boltImageView.contentMode = .scaleAspectFit
        boltImageView.isHidden = true
        boltImageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(boltImageView)

        NSLayoutConstraint.activate([
            percentLabel.topAnchor.constraint(equalTo: topAnchor, constant: 3.0),
            percentLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3.0),
            percentLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3.0),
            percentLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3.0),

            boltImageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            boltImageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            boltImageView.widthAnchor.constraint(equalToConstant: 8.5),
            boltImageView.heightAnchor.constraint(equalToConstant: 9.5)
        ])
    }

    private static func makeChargingBoltIcon(size: CGSize) -> UIImage? {
        UIGraphicsBeginImageContextWithOptions(size, false, 0)
        defer { UIGraphicsEndImageContext() }
        guard let ctx = UIGraphicsGetCurrentContext() else { return nil }
        let w = size.width
        let h = size.height
        let path = UIBezierPath()
        path.move(to: CGPoint(x: w * 0.62, y: h * 0.04))
        path.addLine(to: CGPoint(x: w * 0.16, y: h * 0.56))
        path.addLine(to: CGPoint(x: w * 0.48, y: h * 0.56))
        path.addLine(to: CGPoint(x: w * 0.36, y: h * 0.96))
        path.addLine(to: CGPoint(x: w * 0.84, y: h * 0.44))
        path.addLine(to: CGPoint(x: w * 0.52, y: h * 0.44))
        path.close()
        ctx.setFillColor(UIColor.white.cgColor)
        path.fill()
        return UIGraphicsGetImageFromCurrentImageContext()?.withRenderingMode(.alwaysTemplate)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = min(bounds.width, bounds.height)
        guard side > 4 else { return }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = (side / 2.0) - 1.05
        let circlePath = UIBezierPath(
            arcCenter: center,
            radius: radius,
            startAngle: -.pi / 2.0,
            endAngle: .pi * 1.5,
            clockwise: true
        )
        trackLayer.frame = bounds
        trackLayer.path = circlePath.cgPath
        ringLayer.frame = bounds
        ringLayer.path = circlePath.cgPath
    }

    func applyColors(trackColor: UIColor, ringColor: UIColor, textColor: UIColor) {
        trackLayer.strokeColor = trackColor.cgColor
        ringLayer.strokeColor = ringColor.cgColor
        percentLabel.textColor = textColor
        boltImageView.tintColor = textColor
    }

    func setBatteryLevel(_ fraction: Double, isCharging: Bool = false, animated: Bool) {
        let clamped = CGFloat(min(max(fraction, 0.0), 1.0))
        let pctInt = Int(round(Double(clamped) * 100.0))
        currentPercentInt = pctInt
        isChargingActive = isCharging
        boltImageView.isHidden = !isCharging
        percentLabel.isHidden = isCharging || (pctInt >= 100)
        percentLabel.text = (isCharging || pctInt >= 100) ? nil : "\(pctInt)"

        // Google Pixel style: ring drains clockwise from 12 o'clock as percentage drops
        let targetStart = 1.0 - clamped
        let shouldAnimate = animated && hasConfiguredInitialLevel && abs(currentPercent - clamped) > 0.001
        currentPercent = clamped
        hasConfiguredInitialLevel = true

        if shouldAnimate {
            let anim = CABasicAnimation(keyPath: "strokeStart")
            anim.fromValue = ringLayer.presentation()?.strokeStart ?? ringLayer.strokeStart
            anim.toValue = targetStart
            anim.duration = 0.35
            anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            ringLayer.add(anim, forKey: "batteryStrokeStart")
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ringLayer.strokeStart = targetStart
        ringLayer.isHidden = clamped <= 0.005
        CATransaction.commit()
    }
}

class IPodScreenView: UIView, UITableViewDataSource, UITableViewDelegate, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    var theme: IPodColorTheme = .obsidian {
        didSet { applyTheme() }
    }

    var onActiveCoverImageChanged: ((UIImage?) -> Void)?

    // Modern Seamless Status Bar
    private let headerBar = UIView()
    private let headerSubtleTint = CAGradientLayer()
    private let headerTitleLabel = UILabel()
    private var nonTimerHeaderTitle: String = "iPod"
    private var isSleepTimerHeaderActive: Bool = false
    private let clockLabel = UILabel()
    private let wifiView = IPodStatusWiFiView()
    private let audioOutputIcon = IPodStatusAudioOutputView()
    private let playStateIcon = IPodStatusPlayStateView()
    private let batteryView = IPodCircularBatteryView()
    private var clockTimer: Timer?
    private var defaultPathMonitor: NWPathMonitor?
    private var wifiPathMonitor: NWPathMonitor?
    private let wifiMonitorQueue = DispatchQueue(label: "com.local.ipod.wifiMonitor", qos: .utility)
    private var latestDefaultPath: NWPath?
    private var latestWiFiPath: NWPath?
    private var currentWiFiState: IPodStatusWiFiState = .off
    private var wifiProbeTask: URLSessionDataTask?
    private var lastWiFiProbeTime: CFTimeInterval = 0
    private lazy var wifiProbeSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.allowsCellularAccess = false
        cfg.timeoutIntervalForRequest = 3.0
        cfg.timeoutIntervalForResource = 3.5
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: cfg)
    }()

    // Banner Status Dynamic Island
    private let statusBannerContainer = UIView()
    private let statusBannerPillView = UIView()
    private let statusBannerAccentView = UIView()
    private let statusBannerLabel = UILabel()
    private var audioOutputWidthConstraint: NSLayoutConstraint!
    private var audioOutputTrailingConstraint: NSLayoutConstraint!
    private var statusBannerWidthConstraint: NSLayoutConstraint!
    private var playStateWidthConstraint: NSLayoutConstraint!
    private var playStateTrailingConstraint: NSLayoutConstraint!
    private var statusBannerHeightConstraint: NSLayoutConstraint!
    private var statusBannerIsError = false
    private var statusBannerTimer: Timer?
    private var statusBannerSequence: Int = 0
    private var isStatusBannerVisible = false

    // Launch Boot Overlay, In-LCD Modal & Menu Transitions
    private let bootOverlayView = UIView()
    private let bootAppleLogoView = UIImageView()
    private let modalView = IPodLCDModalView()
    private let coverModalView = IPodPlaylistCoverModalView()
    private let tintModalView = IPodTintPickerModalView()
    private var isBootOverlayDismissed = false
    private var menuTransitionToken: Int = 0
    private var trackTransitionToken: Int = 0
    private var suppressNextOutgoingArtworkSnapshot = false
    private var isRetractingCD = false
    private var cdRetractedBeforeTrackChange = false
    private var pendingCDRetractCompletion: (() -> Void)?
    private var activeTransitionSnapshot: UIView?

    // Menu List View
    private let tableView = UITableView()
    private var rows: [IPodMenuRow] = []
    private(set) var selectedIndex: Int = 0
    private var isModernSettingsMenu = false

    // Horizontal Cover Flow View
    private enum CoverFlowItem {
        case track(IPodTrack)
        case playlist(IPodPlaylistGroup)
        case playlistsCard
        case newPlaylist
        case search
        case refresh
    }

    private let coverFlowContainer = UIView()
    private var coverCollectionView: UICollectionView!
    private let coverCaptionStack = UIStackView()
    private let coverTitleLabel = UILabel()
    private let coverArtistLabel = UILabel()
    private let coverLoadingStack = UIStackView()
    private let coverLoadingSpinner = UIActivityIndicatorView(style: .whiteLarge)
    private let coverLoadingLabel = UILabel()
    private var coverTracks: [IPodTrack] = []
    private var coverPlaylists: [IPodPlaylistGroup] = []
    private var videoPublishedBadges: [String: String] = [:]
    private var coverItems: [CoverFlowItem] = []
    private var hasLeadingSearch = false
    private var hasLeadingNewPlaylist = false
    private var hasLeadingPlaylists = false
    private var isCoverPlaylistMode = false
    private var isCoverPickerMode = false
    private var showPinnedCheckmark = false
    private var coverPickerSelectedIds = Set<String>()
    private var coverPinnedIds = Set<String>()
    private var coverSearchSubtitle: String = "Song title, artist, or album"
    private var coverRefreshTitle: String = "Refresh"
    private var coverRefreshSubtitle: String = "Reload latest songs"
    private var coverRefreshUseBrowseIcon: Bool = false
    private var coverLeadingIsBrowse: Bool = false
    private var coverEmptyTitle: String = "No Songs"
    private var coverEmptySubtitle: String = "Sync music to Library/Documents"
    private var activeSearchQuery: String?
    private(set) var isCoverFlowActive = false
    private(set) var isCoverFlowOffline = false
    private var isLiveTrackMode = false
    private var isCoverVideoMode = false
    private let coverItemWidth: CGFloat = 104
    private let coverItemSpacing: CGFloat = -60
    private var currentCoverItemWidth: CGFloat { isCoverVideoMode ? 182 : coverItemWidth }
    private var currentCoverItemSpacing: CGFloat { isCoverVideoMode ? -124 : coverItemSpacing }
    private var displayLink: CADisplayLink?
    private var targetCoverOffsetX: CGFloat = 0
    private var hiddenCoverReturnIndex: Int?

    var isSearchItemSelected: Bool {
        guard isCoverFlowActive, coverItems.indices.contains(selectedIndex) else { return false }
        if case .search = coverItems[selectedIndex] { return true }
        return false
    }

    var isRefreshItemSelected: Bool {
        guard isCoverFlowActive, coverItems.indices.contains(selectedIndex) else { return false }
        if case .refresh = coverItems[selectedIndex] { return true }
        return false
    }

    var isNewPlaylistItemSelected: Bool {
        guard isCoverFlowActive, coverItems.indices.contains(selectedIndex) else { return false }
        if case .newPlaylist = coverItems[selectedIndex] { return true }
        return false
    }

    var isPlaylistsCardSelected: Bool {
        guard isCoverFlowActive, coverItems.indices.contains(selectedIndex) else { return false }
        if case .playlistsCard = coverItems[selectedIndex] { return true }
        return false
    }

    var selectedPlaylistGroup: IPodPlaylistGroup? {
        guard isCoverFlowActive, coverItems.indices.contains(selectedIndex) else { return nil }
        if case .playlist(let group) = coverItems[selectedIndex] {
            return group
        }
        return nil
    }

    var selectedCoverTrackIndex: Int? {
        guard isCoverFlowActive, coverItems.indices.contains(selectedIndex) else { return nil }
        if case .track = coverItems[selectedIndex] {
            let leadingOffset = (hasLeadingSearch || hasLeadingNewPlaylist || hasLeadingPlaylists) ? 1 : 0
            let idx = selectedIndex - leadingOffset
            return coverTracks.indices.contains(idx) ? idx : nil
        }
        return nil
    }

    // Now Playing View
    private let nowPlayingContainer = UIView()
    private let cdDiscView = IPodCDDiscView()
    private var cdDiscCenterXConstraint: NSLayoutConstraint!
    private let artworkView = UIImageView()
    private let artworkReflectionClipView = UIView()
    private var artworkReflectionClipHeightConstraint: NSLayoutConstraint!
    private let artworkReflectionView = UIImageView()
    private let artworkReflectionMask = CAGradientLayer()
    private let nowPlayingReflectionHeight: CGFloat = 46.0
    private let trackTitleLabel = UILabel()
    private let trackArtistLabel = UILabel()
    private let trackIndexLabel = UILabel()
    private let downloadStatusButton = IPodDownloadStatusButton()
    private var isCurrentTrackStreaming = false
    private let portraitVideoContainer = UIView()
    private var lockFreezeSnapshotView: UIView?
    private let videoPosterImageView = UIImageView()
    let portraitVideoLayer = AVPlayerLayer()
    private let audioOnlyIconView = UIImageView()
    private let videoLoadingSpinner = UIActivityIndicatorView(style: .white)
    private let videoTitleLabel = UILabel()
    private let videoChannelLabel = UILabel()
    private let videoBadgeLabel = UILabel()
    private var portraitVideoWidthConstraint: NSLayoutConstraint!
    private var portraitVideoHeightConstraint: NSLayoutConstraint!
    private var portraitVideoCenterYConstraint: NSLayoutConstraint!
    private var portraitVideoAspectRatio: CGFloat = 16.0 / 9.0
    private var isPortraitVideoMetadataHidden = false
    private var isVideoTrackActive = false
    private var isVideoAudioOnlyActive = false
    private var portraitVideoQualityText = "480p"
    private let lyricsContainerView = UIView()
    private let lyricsSlotsContainer = UIView()
    private let lyricStatusLabel = UILabel()
    private var lyricLabelsByIndex: [Int: UILabel] = [:]
    private let instrumentalSpinnerView = IPodCircularLoadingView()
    private var titleNormalConstraints: [NSLayoutConstraint] = []
    private var titleLyricsConstraints: [NSLayoutConstraint] = []
    private var titleTransitionToken: Int = 0
    private weak var activeTitleMorphLabel: UILabel?
    private let progressTouchArea = UIView()
    private let progressTrack = UIView()
    private let progressFill = UIView()
    private let progressKnob = UIView()
    private let elapsedLabel = UILabel()
    private let remainingLabel = UILabel()
    private var progressWidthConstraint: NSLayoutConstraint!
    private(set) var barMode: IPodNowPlayingBarMode = .duration
    private var lastElapsed: TimeInterval = 0
    private var lastDuration: TimeInterval = 1
    private var lastDisplayedTrackId: String?

    // Lyrics State
    private enum LyricDisplayItem {
        case line(lineIndex: Int, text: String, startTime: TimeInterval?)
        case instrumental(startTime: TimeInterval, endTime: TimeInterval, isIntro: Bool)
    }

    private var currentLyrics: IPodTrackLyrics?
    private var lyricDisplayItems: [LyricDisplayItem] = []
    private var lyricsLoadingTrackId: String?
    private var lyricsUnavailableTrackId: String?
    private var activeDisplayIndex: Int?
    private var displayLyricCenterIndex: Int = 0
    private var isLyricsAutoScroll: Bool = true
    private var isPlaybackRunningForLyrics: Bool = false
    private var lastLyricsSyncElapsed: TimeInterval = 0
    private var lastLyricsSyncTimestamp: CFTimeInterval = CACurrentMediaTime()
    private var lyricsDisplayLink: CADisplayLink?
    private var lastLyricsLayoutSize: CGSize = .zero
    private var lyricStyledActiveByIndex: [Int: Bool] = [:]
    private var cachedDisplayHeights: [CGFloat] = []
    private var cachedMeasureWidth: CGFloat = 0
    private var visualLyricPos: CGFloat = 0
    private var targetLyricPos: CGFloat = 0
    private var lyricAnimStartPos: CGFloat = 0
    private var lyricAnimStartTime: CFTimeInterval = 0
    private var lyricAnimDuration: TimeInterval = 0
    private var isManualFastScrolling: Bool = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 8
        layer.borderWidth = 0
        layer.borderColor = nil
        clipsToBounds = true
        setupUI()
        applyTheme()
        startClockTimer()
        startWiFiMonitoring()
    }

    deinit {
        clockTimer?.invalidate()
        displayLink?.invalidate()
        lyricsDisplayLink?.invalidate()
        defaultPathMonitor?.cancel()
        wifiPathMonitor?.cancel()
        wifiProbeTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupUI() {
        headerBar.backgroundColor = .clear
        headerBar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerBar)

        headerSubtleTint.locations = [0.0, 1.0]
        headerBar.layer.insertSublayer(headerSubtleTint, at: 0)

        headerTitleLabel.text = "iPod"
        headerTitleLabel.font = UIFont.systemFont(ofSize: 12, weight: .bold)
        headerTitleLabel.textAlignment = .left
        headerTitleLabel.lineBreakMode = .byTruncatingTail
        headerTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(headerTitleLabel)

        clockLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        clockLabel.textAlignment = .center
        clockLabel.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(clockLabel)

        wifiView.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(wifiView)
        audioOutputIcon.translatesAutoresizingMaskIntoConstraints = false
        audioOutputIcon.isSpeaker = IPodAppearancePreferences.shared.isSpeakerOutputEnabled
        headerBar.addSubview(audioOutputIcon)

        playStateIcon.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(playStateIcon)

        batteryView.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(batteryView)

        // Menu Table
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(IPodMenuCell.self, forCellReuseIdentifier: "IPodCell")
        tableView.rowHeight = 40
        tableView.estimatedRowHeight = 0
        tableView.estimatedSectionHeaderHeight = 0
        tableView.estimatedSectionFooterHeight = 0
        if #available(iOS 11.0, *) {
            tableView.contentInsetAdjustmentBehavior = .never
        }
        tableView.separatorStyle = .none
        tableView.backgroundColor = .clear
        tableView.isUserInteractionEnabled = false
        tableView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tableView)

        // Cover Flow Container
        coverFlowContainer.isHidden = true
        coverFlowContainer.isUserInteractionEnabled = false
        coverFlowContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(coverFlowContainer)

        let flowLayout = UICollectionViewFlowLayout()
        flowLayout.scrollDirection = .horizontal
        flowLayout.minimumLineSpacing = coverItemSpacing
        flowLayout.itemSize = CGSize(width: coverItemWidth, height: 184)

        coverCollectionView = UICollectionView(frame: .zero, collectionViewLayout: flowLayout)
        coverCollectionView.dataSource = self
        coverCollectionView.delegate = self
        coverCollectionView.register(IPodCoverFlowCell.self, forCellWithReuseIdentifier: "CoverCell")
        coverCollectionView.backgroundColor = .clear
        coverCollectionView.showsHorizontalScrollIndicator = false
        coverCollectionView.isScrollEnabled = false
        coverCollectionView.isUserInteractionEnabled = false
        coverCollectionView.translatesAutoresizingMaskIntoConstraints = false
        coverFlowContainer.addSubview(coverCollectionView)

        let bottomCaptionGuide = UILayoutGuide()
        coverFlowContainer.addLayoutGuide(bottomCaptionGuide)

        coverCaptionStack.axis = .vertical
        coverCaptionStack.alignment = .center
        coverCaptionStack.spacing = 2
        coverCaptionStack.isUserInteractionEnabled = false
        coverCaptionStack.translatesAutoresizingMaskIntoConstraints = false
        coverFlowContainer.addSubview(coverCaptionStack)

        coverTitleLabel.font = UIFont.systemFont(ofSize: 14, weight: .bold)
        coverTitleLabel.textAlignment = .center
        coverTitleLabel.lineBreakMode = .byTruncatingTail
        coverCaptionStack.addArrangedSubview(coverTitleLabel)

        coverArtistLabel.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        coverArtistLabel.textAlignment = .center
        coverArtistLabel.lineBreakMode = .byTruncatingTail
        coverCaptionStack.addArrangedSubview(coverArtistLabel)

        coverLoadingStack.axis = .vertical
        coverLoadingStack.alignment = .center
        coverLoadingStack.spacing = 10
        coverLoadingStack.isHidden = true
        coverLoadingStack.translatesAutoresizingMaskIntoConstraints = false
        coverFlowContainer.addSubview(coverLoadingStack)

        coverLoadingSpinner.hidesWhenStopped = true
        coverLoadingStack.addArrangedSubview(coverLoadingSpinner)

        coverLoadingLabel.text = "Loading songs..."
        coverLoadingLabel.font = UIFont.systemFont(ofSize: 12.5, weight: .semibold)
        coverLoadingLabel.textAlignment = .center
        coverLoadingStack.addArrangedSubview(coverLoadingLabel)

        // Now Playing Container
        nowPlayingContainer.isHidden = true
        nowPlayingContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(nowPlayingContainer)

        cdDiscView.isHidden = true
        cdDiscView.alpha = 0.0
        cdDiscView.translatesAutoresizingMaskIntoConstraints = false
        nowPlayingContainer.addSubview(cdDiscView)

        artworkView.contentMode = .scaleAspectFill
        artworkView.clipsToBounds = true
        artworkView.layer.borderWidth = 0
        artworkView.layer.borderColor = nil
        artworkView.backgroundColor = UIColor(white: 0.25, alpha: 1.0)
        artworkView.isUserInteractionEnabled = false
        artworkView.translatesAutoresizingMaskIntoConstraints = false
        nowPlayingContainer.addSubview(artworkView)

        artworkReflectionClipView.clipsToBounds = true
        artworkReflectionClipView.isUserInteractionEnabled = false
        artworkReflectionClipView.translatesAutoresizingMaskIntoConstraints = false
        nowPlayingContainer.insertSubview(artworkReflectionClipView, belowSubview: artworkView)

        artworkReflectionView.contentMode = .scaleAspectFill
        artworkReflectionView.clipsToBounds = true
        artworkReflectionView.alpha = 0.28
        artworkReflectionView.transform = CGAffineTransform(scaleX: 1.0, y: -1.0)
        artworkReflectionView.translatesAutoresizingMaskIntoConstraints = false
        artworkReflectionClipView.addSubview(artworkReflectionView)

        artworkReflectionMask.colors = [
            UIColor(white: 1.0, alpha: 0.86).cgColor,
            UIColor(white: 1.0, alpha: 0.54).cgColor,
            UIColor(white: 1.0, alpha: 0.20).cgColor,
            UIColor.clear.cgColor,
            UIColor.clear.cgColor
        ]
        artworkReflectionMask.locations = [0.0, 0.22, 0.58, 0.94, 1.0]
        artworkReflectionClipView.layer.mask = artworkReflectionMask

        artworkReflectionClipHeightConstraint = artworkReflectionClipView.heightAnchor.constraint(equalToConstant: nowPlayingReflectionHeight)

        trackTitleLabel.font = UIFont.systemFont(ofSize: 15.5, weight: .bold)
        trackTitleLabel.numberOfLines = 2
        trackTitleLabel.lineBreakMode = .byTruncatingTail
        trackTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        nowPlayingContainer.addSubview(trackTitleLabel)

        trackArtistLabel.font = UIFont.systemFont(ofSize: 13, weight: .medium)
        trackArtistLabel.numberOfLines = 1
        trackArtistLabel.lineBreakMode = .byTruncatingTail
        trackArtistLabel.translatesAutoresizingMaskIntoConstraints = false
        nowPlayingContainer.addSubview(trackArtistLabel)

        trackIndexLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        trackIndexLabel.translatesAutoresizingMaskIntoConstraints = false
        nowPlayingContainer.addSubview(trackIndexLabel)

        downloadStatusButton.isHidden = true
        downloadStatusButton.isUserInteractionEnabled = false
        downloadStatusButton.translatesAutoresizingMaskIntoConstraints = false
        nowPlayingContainer.addSubview(downloadStatusButton)

        portraitVideoContainer.backgroundColor = .black
        portraitVideoContainer.layer.cornerRadius = 6
        portraitVideoContainer.clipsToBounds = true
        portraitVideoContainer.isHidden = true
        portraitVideoContainer.isUserInteractionEnabled = false
        portraitVideoContainer.translatesAutoresizingMaskIntoConstraints = false
        nowPlayingContainer.addSubview(portraitVideoContainer)

        videoPosterImageView.contentMode = .scaleAspectFill
        videoPosterImageView.clipsToBounds = true
        videoPosterImageView.alpha = 0.0
        videoPosterImageView.isUserInteractionEnabled = false
        videoPosterImageView.translatesAutoresizingMaskIntoConstraints = false
        portraitVideoContainer.addSubview(videoPosterImageView)

        portraitVideoLayer.videoGravity = .resizeAspect
        portraitVideoLayer.backgroundColor = UIColor.clear.cgColor
        portraitVideoContainer.layer.insertSublayer(portraitVideoLayer, above: videoPosterImageView.layer)

        audioOnlyIconView.image = makeAudioOnlyHeadphonesIcon(size: CGSize(width: 52, height: 52))
        audioOnlyIconView.contentMode = .scaleAspectFit
        audioOnlyIconView.isHidden = true
        audioOnlyIconView.isUserInteractionEnabled = false
        audioOnlyIconView.translatesAutoresizingMaskIntoConstraints = false
        portraitVideoContainer.addSubview(audioOnlyIconView)

        videoLoadingSpinner.hidesWhenStopped = true
        videoLoadingSpinner.color = .white
        videoLoadingSpinner.isHidden = true
        videoLoadingSpinner.translatesAutoresizingMaskIntoConstraints = false
        portraitVideoContainer.addSubview(videoLoadingSpinner)

        videoTitleLabel.font = UIFont.systemFont(ofSize: 13.0, weight: .bold)
        videoTitleLabel.numberOfLines = 1
        videoTitleLabel.lineBreakMode = .byTruncatingTail
        videoTitleLabel.isHidden = true
        videoTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        nowPlayingContainer.addSubview(videoTitleLabel)

        videoChannelLabel.font = UIFont.systemFont(ofSize: 11.5, weight: .medium)
        videoChannelLabel.numberOfLines = 1
        videoChannelLabel.lineBreakMode = .byTruncatingTail
        videoChannelLabel.isHidden = true
        videoChannelLabel.translatesAutoresizingMaskIntoConstraints = false
        nowPlayingContainer.addSubview(videoChannelLabel)

        videoBadgeLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .bold)
        videoBadgeLabel.layer.cornerRadius = 4
        videoBadgeLabel.clipsToBounds = true
        videoBadgeLabel.textAlignment = .center
        videoBadgeLabel.isHidden = true
        videoBadgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        videoBadgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        videoBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        nowPlayingContainer.addSubview(videoBadgeLabel)

        lyricsContainerView.clipsToBounds = true
        lyricsContainerView.isHidden = true
        lyricsContainerView.alpha = 0.0
        lyricsContainerView.isUserInteractionEnabled = false
        lyricsContainerView.translatesAutoresizingMaskIntoConstraints = false
        nowPlayingContainer.addSubview(lyricsContainerView)

        lyricsSlotsContainer.backgroundColor = .clear
        lyricsSlotsContainer.translatesAutoresizingMaskIntoConstraints = false
        lyricsContainerView.addSubview(lyricsSlotsContainer)

        lyricStatusLabel.textAlignment = .center
        lyricStatusLabel.numberOfLines = 0
        lyricStatusLabel.lineBreakMode = .byWordWrapping
        lyricStatusLabel.font = UIFont.systemFont(ofSize: 12.0, weight: .semibold)
        lyricStatusLabel.isHidden = true
        lyricStatusLabel.translatesAutoresizingMaskIntoConstraints = false
        lyricsSlotsContainer.addSubview(lyricStatusLabel)

        instrumentalSpinnerView.isHidden = true
        instrumentalSpinnerView.translatesAutoresizingMaskIntoConstraints = false
        lyricsSlotsContainer.addSubview(instrumentalSpinnerView)

        elapsedLabel.text = "0:00"
        elapsedLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        elapsedLabel.adjustsFontSizeToFitWidth = true
        elapsedLabel.minimumScaleFactor = 0.72
        elapsedLabel.translatesAutoresizingMaskIntoConstraints = false
        nowPlayingContainer.addSubview(elapsedLabel)

        remainingLabel.text = "-0:00"
        remainingLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        remainingLabel.textAlignment = .right
        remainingLabel.adjustsFontSizeToFitWidth = true
        remainingLabel.minimumScaleFactor = 0.72
        remainingLabel.translatesAutoresizingMaskIntoConstraints = false
        nowPlayingContainer.addSubview(remainingLabel)

        progressTouchArea.backgroundColor = .clear
        progressTouchArea.isUserInteractionEnabled = false
        progressTouchArea.translatesAutoresizingMaskIntoConstraints = false
        nowPlayingContainer.addSubview(progressTouchArea)

        progressTrack.layer.cornerRadius = 1.5
        progressTrack.isUserInteractionEnabled = false
        progressTrack.translatesAutoresizingMaskIntoConstraints = false
        progressTouchArea.addSubview(progressTrack)

        progressFill.layer.cornerRadius = 1.5
        progressFill.translatesAutoresizingMaskIntoConstraints = false
        progressTrack.addSubview(progressFill)
        progressWidthConstraint = progressFill.widthAnchor.constraint(equalToConstant: 0)

        progressKnob.backgroundColor = .white
        progressKnob.layer.cornerRadius = 5.0
        progressKnob.layer.shadowColor = UIColor.black.cgColor
        progressKnob.layer.shadowOpacity = 0.35
        progressKnob.layer.shadowOffset = CGSize(width: 0, height: 1)
        progressKnob.layer.shadowRadius = 2
        progressKnob.isUserInteractionEnabled = false
        progressKnob.translatesAutoresizingMaskIntoConstraints = false
        progressTouchArea.addSubview(progressKnob)

        statusBannerContainer.layer.shadowColor = UIColor.black.cgColor
        statusBannerContainer.layer.shadowRadius = 6
        statusBannerContainer.layer.shadowOffset = CGSize(width: 0, height: 2)
        statusBannerContainer.clipsToBounds = false
        statusBannerContainer.isUserInteractionEnabled = false
        statusBannerContainer.alpha = 0.0
        statusBannerContainer.transform = CGAffineTransform(scaleX: 0.78, y: 0.78)
        statusBannerContainer.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(statusBannerContainer)

        statusBannerPillView.layer.cornerRadius = 11
        statusBannerPillView.layer.borderWidth = 0.8
        statusBannerPillView.clipsToBounds = true
        statusBannerPillView.translatesAutoresizingMaskIntoConstraints = false
        statusBannerContainer.addSubview(statusBannerPillView)

        statusBannerAccentView.layer.cornerRadius = 3.0
        statusBannerAccentView.alpha = 0.0
        statusBannerAccentView.translatesAutoresizingMaskIntoConstraints = false
        statusBannerPillView.addSubview(statusBannerAccentView)

        statusBannerLabel.font = UIFont.systemFont(ofSize: 10.5, weight: .semibold)
        statusBannerLabel.textAlignment = .left
        statusBannerLabel.numberOfLines = 1
        statusBannerLabel.lineBreakMode = .byTruncatingTail
        statusBannerLabel.adjustsFontSizeToFitWidth = true
        statusBannerLabel.minimumScaleFactor = 0.82
        statusBannerLabel.alpha = 0.0
        statusBannerLabel.translatesAutoresizingMaskIntoConstraints = false
        statusBannerPillView.addSubview(statusBannerLabel)

        bootOverlayView.isUserInteractionEnabled = false
        bootOverlayView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bootOverlayView)

        bootAppleLogoView.image = makeBootAppleLogoIcon(size: CGSize(width: 54, height: 54))
        bootAppleLogoView.contentMode = .scaleAspectFit
        bootAppleLogoView.tintColor = .white
        bootAppleLogoView.alpha = 0.0
        bootAppleLogoView.transform = CGAffineTransform(scaleX: 0.84, y: 0.84)
        bootAppleLogoView.translatesAutoresizingMaskIntoConstraints = false
        bootOverlayView.addSubview(bootAppleLogoView)

        modalView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(modalView)

        coverModalView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(coverModalView)

        tintModalView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tintModalView)

        audioOutputWidthConstraint = audioOutputIcon.widthAnchor.constraint(equalToConstant: 0)
        audioOutputTrailingConstraint = audioOutputIcon.trailingAnchor.constraint(equalTo: wifiView.leadingAnchor, constant: 0)
        audioOutputIcon.isHidden = true
        playStateWidthConstraint = playStateIcon.widthAnchor.constraint(equalToConstant: 0)
        playStateTrailingConstraint = playStateIcon.trailingAnchor.constraint(equalTo: batteryView.leadingAnchor, constant: 0)
        playStateIcon.isHidden = true
        statusBannerWidthConstraint = statusBannerContainer.widthAnchor.constraint(equalToConstant: 22)
        statusBannerHeightConstraint = statusBannerContainer.heightAnchor.constraint(equalToConstant: 22)

        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel
        let pctDouble = level >= 0 ? min(max(Double(level), 0.0), 1.0) : 0.85
        let bState = UIDevice.current.batteryState
        batteryView.setBatteryLevel(pctDouble, isCharging: (bState == .charging || bState == .full), animated: false)

        titleNormalConstraints = [
            trackTitleLabel.leadingAnchor.constraint(equalTo: artworkView.trailingAnchor, constant: 14),
            trackTitleLabel.trailingAnchor.constraint(equalTo: nowPlayingContainer.trailingAnchor, constant: -18),
            trackTitleLabel.bottomAnchor.constraint(equalTo: trackArtistLabel.topAnchor, constant: -4)
        ]

        titleLyricsConstraints = [
            trackTitleLabel.leadingAnchor.constraint(equalTo: artworkView.leadingAnchor, constant: 2),
            trackTitleLabel.trailingAnchor.constraint(equalTo: artworkView.trailingAnchor, constant: -2),
            trackTitleLabel.topAnchor.constraint(equalTo: artworkView.bottomAnchor, constant: 6),
            trackTitleLabel.bottomAnchor.constraint(lessThanOrEqualTo: progressTouchArea.topAnchor, constant: -2)
        ]

        NSLayoutConstraint.activate([
            headerBar.topAnchor.constraint(equalTo: topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerBar.heightAnchor.constraint(equalToConstant: 28),

            headerTitleLabel.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 14),
            headerTitleLabel.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            headerTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: clockLabel.leadingAnchor, constant: -6),

            clockLabel.centerXAnchor.constraint(equalTo: headerBar.centerXAnchor),
            clockLabel.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            clockLabel.widthAnchor.constraint(equalToConstant: 46),

            batteryView.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -12),
            batteryView.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            batteryView.widthAnchor.constraint(equalToConstant: 15),
            batteryView.heightAnchor.constraint(equalToConstant: 15),

            playStateTrailingConstraint,
            playStateIcon.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            playStateWidthConstraint,
            playStateIcon.heightAnchor.constraint(equalToConstant: 11),
            playStateIcon.leadingAnchor.constraint(greaterThanOrEqualTo: clockLabel.trailingAnchor, constant: 4),

            wifiView.trailingAnchor.constraint(equalTo: playStateIcon.leadingAnchor, constant: -5),
            wifiView.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            wifiView.widthAnchor.constraint(equalToConstant: 14),
            wifiView.heightAnchor.constraint(equalToConstant: 11),
            audioOutputTrailingConstraint,
            audioOutputIcon.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            audioOutputWidthConstraint,
            audioOutputIcon.heightAnchor.constraint(equalToConstant: 11),
            audioOutputIcon.leadingAnchor.constraint(greaterThanOrEqualTo: clockLabel.trailingAnchor, constant: 4),

            coverLoadingStack.centerXAnchor.constraint(equalTo: coverFlowContainer.centerXAnchor),
            coverLoadingStack.centerYAnchor.constraint(equalTo: coverFlowContainer.centerYAnchor, constant: -6),

            tableView.topAnchor.constraint(equalTo: headerBar.bottomAnchor, constant: 6),
            tableView.leadingAnchor.constraint(equalTo: leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),

            coverFlowContainer.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            coverFlowContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            coverFlowContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            coverFlowContainer.bottomAnchor.constraint(equalTo: bottomAnchor),

            coverCollectionView.topAnchor.constraint(equalTo: coverFlowContainer.topAnchor, constant: 4),
            coverCollectionView.leadingAnchor.constraint(equalTo: coverFlowContainer.leadingAnchor),
            coverCollectionView.trailingAnchor.constraint(equalTo: coverFlowContainer.trailingAnchor),
            coverCollectionView.bottomAnchor.constraint(equalTo: coverFlowContainer.bottomAnchor),

            bottomCaptionGuide.topAnchor.constraint(equalTo: coverFlowContainer.topAnchor, constant: 112),
            bottomCaptionGuide.bottomAnchor.constraint(equalTo: coverFlowContainer.bottomAnchor),
            bottomCaptionGuide.leadingAnchor.constraint(equalTo: coverFlowContainer.leadingAnchor, constant: 14),
            bottomCaptionGuide.trailingAnchor.constraint(equalTo: coverFlowContainer.trailingAnchor, constant: -14),

            coverCaptionStack.centerXAnchor.constraint(equalTo: bottomCaptionGuide.centerXAnchor),
            coverCaptionStack.centerYAnchor.constraint(equalTo: bottomCaptionGuide.centerYAnchor),
            coverCaptionStack.leadingAnchor.constraint(greaterThanOrEqualTo: bottomCaptionGuide.leadingAnchor),
            coverCaptionStack.trailingAnchor.constraint(lessThanOrEqualTo: bottomCaptionGuide.trailingAnchor),

            nowPlayingContainer.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            nowPlayingContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            nowPlayingContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            nowPlayingContainer.bottomAnchor.constraint(equalTo: bottomAnchor),

            artworkView.topAnchor.constraint(equalTo: nowPlayingContainer.topAnchor, constant: 12),
            artworkView.leadingAnchor.constraint(equalTo: nowPlayingContainer.leadingAnchor, constant: 18),
            artworkView.widthAnchor.constraint(equalToConstant: 124),
            artworkView.heightAnchor.constraint(equalToConstant: 124),

            cdDiscView.centerYAnchor.constraint(equalTo: artworkView.centerYAnchor),
            cdDiscView.widthAnchor.constraint(equalToConstant: 114),
            cdDiscView.heightAnchor.constraint(equalToConstant: 114),
            {
                let c = cdDiscView.centerXAnchor.constraint(equalTo: artworkView.centerXAnchor, constant: 0)
                cdDiscCenterXConstraint = c
                return c
            }(),

            artworkReflectionClipView.topAnchor.constraint(equalTo: artworkView.bottomAnchor, constant: 2),
            artworkReflectionClipView.centerXAnchor.constraint(equalTo: artworkView.centerXAnchor),
            artworkReflectionClipView.widthAnchor.constraint(equalToConstant: 124),
            artworkReflectionClipHeightConstraint,

            artworkReflectionView.topAnchor.constraint(equalTo: artworkReflectionClipView.topAnchor),
            artworkReflectionView.centerXAnchor.constraint(equalTo: artworkReflectionClipView.centerXAnchor),
            artworkReflectionView.widthAnchor.constraint(equalToConstant: 124),
            artworkReflectionView.heightAnchor.constraint(equalToConstant: 124),

            trackArtistLabel.leadingAnchor.constraint(equalTo: artworkView.trailingAnchor, constant: 14),
            trackArtistLabel.trailingAnchor.constraint(equalTo: nowPlayingContainer.trailingAnchor, constant: -18),
            trackArtistLabel.bottomAnchor.constraint(equalTo: artworkView.centerYAnchor, constant: 18),

            trackIndexLabel.leadingAnchor.constraint(equalTo: artworkView.trailingAnchor, constant: 14),
            trackIndexLabel.trailingAnchor.constraint(lessThanOrEqualTo: downloadStatusButton.leadingAnchor, constant: -6),
            trackIndexLabel.bottomAnchor.constraint(equalTo: artworkView.bottomAnchor, constant: -2),

            downloadStatusButton.trailingAnchor.constraint(equalTo: nowPlayingContainer.trailingAnchor, constant: -16),
            downloadStatusButton.centerYAnchor.constraint(equalTo: trackIndexLabel.centerYAnchor),
            downloadStatusButton.widthAnchor.constraint(equalToConstant: 26),
            downloadStatusButton.heightAnchor.constraint(equalToConstant: 26),

            portraitVideoContainer.centerXAnchor.constraint(equalTo: nowPlayingContainer.centerXAnchor),
            {
                let c = portraitVideoContainer.centerYAnchor.constraint(equalTo: nowPlayingContainer.centerYAnchor, constant: 0)
                portraitVideoCenterYConstraint = c
                return c
            }(),
            {
                let c = portraitVideoContainer.widthAnchor.constraint(equalToConstant: 320)
                portraitVideoWidthConstraint = c
                return c
            }(),
            {
                let c = portraitVideoContainer.heightAnchor.constraint(equalToConstant: 180)
                portraitVideoHeightConstraint = c
                return c
            }(),

            videoLoadingSpinner.centerXAnchor.constraint(equalTo: portraitVideoContainer.centerXAnchor),
            videoLoadingSpinner.centerYAnchor.constraint(equalTo: portraitVideoContainer.centerYAnchor),
            videoLoadingSpinner.widthAnchor.constraint(equalToConstant: 24),
            videoLoadingSpinner.heightAnchor.constraint(equalToConstant: 24),

            videoPosterImageView.topAnchor.constraint(equalTo: portraitVideoContainer.topAnchor),
            videoPosterImageView.bottomAnchor.constraint(equalTo: portraitVideoContainer.bottomAnchor),
            videoPosterImageView.leadingAnchor.constraint(equalTo: portraitVideoContainer.leadingAnchor),
            videoPosterImageView.trailingAnchor.constraint(equalTo: portraitVideoContainer.trailingAnchor),

            audioOnlyIconView.centerXAnchor.constraint(equalTo: portraitVideoContainer.centerXAnchor),
            audioOnlyIconView.centerYAnchor.constraint(equalTo: portraitVideoContainer.centerYAnchor),
            audioOnlyIconView.widthAnchor.constraint(equalToConstant: 52),
            audioOnlyIconView.heightAnchor.constraint(equalToConstant: 52),

            videoTitleLabel.topAnchor.constraint(equalTo: portraitVideoContainer.bottomAnchor, constant: 5),
            videoTitleLabel.leadingAnchor.constraint(equalTo: nowPlayingContainer.leadingAnchor, constant: 18),
            videoTitleLabel.trailingAnchor.constraint(equalTo: nowPlayingContainer.trailingAnchor, constant: -18),

            videoChannelLabel.topAnchor.constraint(equalTo: videoTitleLabel.bottomAnchor, constant: 2),
            videoChannelLabel.leadingAnchor.constraint(equalTo: nowPlayingContainer.leadingAnchor, constant: 18),
            videoChannelLabel.trailingAnchor.constraint(lessThanOrEqualTo: videoBadgeLabel.leadingAnchor, constant: -8),

            videoBadgeLabel.centerYAnchor.constraint(equalTo: videoChannelLabel.centerYAnchor),
            videoBadgeLabel.trailingAnchor.constraint(equalTo: nowPlayingContainer.trailingAnchor, constant: -18),
            videoBadgeLabel.heightAnchor.constraint(equalToConstant: 15),

            lyricsContainerView.topAnchor.constraint(equalTo: artworkView.topAnchor),
            lyricsContainerView.bottomAnchor.constraint(equalTo: artworkView.bottomAnchor),
            lyricsContainerView.leadingAnchor.constraint(equalTo: artworkView.trailingAnchor, constant: 10),
            lyricsContainerView.trailingAnchor.constraint(equalTo: nowPlayingContainer.trailingAnchor, constant: -12),

            lyricsSlotsContainer.topAnchor.constraint(equalTo: lyricsContainerView.topAnchor),
            lyricsSlotsContainer.bottomAnchor.constraint(equalTo: lyricsContainerView.bottomAnchor),
            lyricsSlotsContainer.leadingAnchor.constraint(equalTo: lyricsContainerView.leadingAnchor),
            lyricsSlotsContainer.trailingAnchor.constraint(equalTo: lyricsContainerView.trailingAnchor),

            lyricStatusLabel.leadingAnchor.constraint(equalTo: lyricsSlotsContainer.leadingAnchor, constant: 4),
            lyricStatusLabel.trailingAnchor.constraint(equalTo: lyricsSlotsContainer.trailingAnchor, constant: -4),
            lyricStatusLabel.centerYAnchor.constraint(equalTo: lyricsSlotsContainer.centerYAnchor),

            instrumentalSpinnerView.centerXAnchor.constraint(equalTo: lyricsSlotsContainer.centerXAnchor),
            instrumentalSpinnerView.centerYAnchor.constraint(equalTo: lyricsSlotsContainer.centerYAnchor),
            instrumentalSpinnerView.widthAnchor.constraint(equalToConstant: 24),
            instrumentalSpinnerView.heightAnchor.constraint(equalToConstant: 24),

            elapsedLabel.leadingAnchor.constraint(equalTo: nowPlayingContainer.leadingAnchor, constant: 18),
            elapsedLabel.bottomAnchor.constraint(equalTo: nowPlayingContainer.bottomAnchor, constant: -16),
            elapsedLabel.widthAnchor.constraint(equalToConstant: 36),

            remainingLabel.trailingAnchor.constraint(equalTo: nowPlayingContainer.trailingAnchor, constant: -18),
            remainingLabel.centerYAnchor.constraint(equalTo: elapsedLabel.centerYAnchor),
            remainingLabel.widthAnchor.constraint(equalToConstant: 40),

            progressTouchArea.leadingAnchor.constraint(equalTo: nowPlayingContainer.leadingAnchor, constant: 66),
            progressTouchArea.trailingAnchor.constraint(equalTo: nowPlayingContainer.trailingAnchor, constant: -66),
            progressTouchArea.centerYAnchor.constraint(equalTo: elapsedLabel.centerYAnchor),
            progressTouchArea.heightAnchor.constraint(equalToConstant: 24),

            progressTrack.leadingAnchor.constraint(equalTo: progressTouchArea.leadingAnchor),
            progressTrack.trailingAnchor.constraint(equalTo: progressTouchArea.trailingAnchor),
            progressTrack.centerYAnchor.constraint(equalTo: progressTouchArea.centerYAnchor),
            progressTrack.heightAnchor.constraint(equalToConstant: 2.5),

            progressFill.topAnchor.constraint(equalTo: progressTrack.topAnchor),
            progressFill.bottomAnchor.constraint(equalTo: progressTrack.bottomAnchor),
            progressFill.leadingAnchor.constraint(equalTo: progressTrack.leadingAnchor),
            progressWidthConstraint,

            progressKnob.centerYAnchor.constraint(equalTo: progressTrack.centerYAnchor),
            progressKnob.centerXAnchor.constraint(equalTo: progressFill.trailingAnchor),
            progressKnob.widthAnchor.constraint(equalToConstant: 10),
            progressKnob.heightAnchor.constraint(equalToConstant: 10),

            statusBannerContainer.centerXAnchor.constraint(equalTo: headerBar.centerXAnchor),
            statusBannerContainer.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            statusBannerHeightConstraint,
            statusBannerWidthConstraint,

            statusBannerPillView.topAnchor.constraint(equalTo: statusBannerContainer.topAnchor),
            statusBannerPillView.bottomAnchor.constraint(equalTo: statusBannerContainer.bottomAnchor),
            statusBannerPillView.leadingAnchor.constraint(equalTo: statusBannerContainer.leadingAnchor),
            statusBannerPillView.trailingAnchor.constraint(equalTo: statusBannerContainer.trailingAnchor),

            statusBannerAccentView.leadingAnchor.constraint(equalTo: statusBannerPillView.leadingAnchor, constant: 10),
            statusBannerAccentView.centerYAnchor.constraint(equalTo: statusBannerPillView.centerYAnchor),
            statusBannerAccentView.widthAnchor.constraint(equalToConstant: 6),
            statusBannerAccentView.heightAnchor.constraint(equalToConstant: 6),

            statusBannerLabel.leadingAnchor.constraint(equalTo: statusBannerAccentView.trailingAnchor, constant: 7),
            {
                let c = statusBannerLabel.trailingAnchor.constraint(equalTo: statusBannerPillView.trailingAnchor, constant: -11)
                c.priority = .defaultHigh
                return c
            }(),
            statusBannerLabel.centerYAnchor.constraint(equalTo: statusBannerPillView.centerYAnchor),

            bootOverlayView.topAnchor.constraint(equalTo: topAnchor),
            bootOverlayView.bottomAnchor.constraint(equalTo: bottomAnchor),
            bootOverlayView.leadingAnchor.constraint(equalTo: leadingAnchor),
            bootOverlayView.trailingAnchor.constraint(equalTo: trailingAnchor),

            bootAppleLogoView.centerXAnchor.constraint(equalTo: bootOverlayView.centerXAnchor),
            bootAppleLogoView.centerYAnchor.constraint(equalTo: bootOverlayView.centerYAnchor),
            bootAppleLogoView.widthAnchor.constraint(equalToConstant: 54),
            bootAppleLogoView.heightAnchor.constraint(equalToConstant: 54),

            modalView.topAnchor.constraint(equalTo: topAnchor),
            modalView.bottomAnchor.constraint(equalTo: bottomAnchor),
            modalView.leadingAnchor.constraint(equalTo: leadingAnchor),
            modalView.trailingAnchor.constraint(equalTo: trailingAnchor),

            coverModalView.topAnchor.constraint(equalTo: topAnchor),
            coverModalView.bottomAnchor.constraint(equalTo: bottomAnchor),
            coverModalView.leadingAnchor.constraint(equalTo: leadingAnchor),
            coverModalView.trailingAnchor.constraint(equalTo: trailingAnchor),

            tintModalView.topAnchor.constraint(equalTo: topAnchor),
            tintModalView.bottomAnchor.constraint(equalTo: bottomAnchor),
            tintModalView.leadingAnchor.constraint(equalTo: leadingAnchor),
            tintModalView.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
        NSLayoutConstraint.activate(titleNormalConstraints)
    }

    private func statusBarAccessoryViews() -> [UIView] {
        return [headerTitleLabel, clockLabel, audioOutputIcon, wifiView, playStateIcon, batteryView]
    }

    private func applyStatusBannerTheme() {
        let errorAccent = UIColor(red: 0.88, green: 0.28, blue: 0.28, alpha: 1.0)
        statusBannerAccentView.backgroundColor = statusBannerIsError ? errorAccent : theme.highlightTop
        statusBannerLabel.textColor = theme.primaryText

        switch theme {
        case .obsidian:
            statusBannerPillView.backgroundColor = UIColor(red: 0.13, green: 0.14, blue: 0.18, alpha: 0.96)
            statusBannerPillView.layer.borderColor = (statusBannerIsError
                ? errorAccent.withAlphaComponent(0.45)
                : UIColor(white: 1.0, alpha: 0.18)).cgColor
            statusBannerContainer.layer.shadowOpacity = 0.34
        case .sandstone:
            statusBannerPillView.backgroundColor = UIColor(red: 0.99, green: 0.96, blue: 0.90, alpha: 0.98)
            statusBannerPillView.layer.borderColor = (statusBannerIsError
                ? errorAccent.withAlphaComponent(0.38)
                : theme.highlightTop.withAlphaComponent(0.36)).cgColor
            statusBannerContainer.layer.shadowOpacity = 0.16
        case .glacier:
            statusBannerPillView.backgroundColor = UIColor(red: 0.98, green: 0.99, blue: 1.0, alpha: 0.98)
            statusBannerPillView.layer.borderColor = (statusBannerIsError
                ? errorAccent.withAlphaComponent(0.38)
                : theme.highlightTop.withAlphaComponent(0.32)).cgColor
            statusBannerContainer.layer.shadowOpacity = 0.14
        }
    }

    func showStatusBanner(_ message: String) {
        statusBannerTimer?.invalidate()
        DispatchQueue.main.async {
            self.statusBannerSequence += 1
            let seq = self.statusBannerSequence

            let lower = message.lowercased()
            self.statusBannerIsError = lower.contains("failed")
                || lower.contains("unable")
                || lower.contains("cannot")
                || lower.contains("no internet")
                || lower.contains("not found")
                || lower.contains("not downloaded")
                || lower.contains("no song")
                || lower.contains("empty")
                || lower.contains("missing")
                || lower.contains("error")

            self.statusBannerLabel.numberOfLines = 1
            self.statusBannerLabel.lineBreakMode = .byTruncatingTail
            self.statusBannerLabel.text = message
            self.applyStatusBannerTheme()
            self.headerBar.bringSubviewToFront(self.statusBannerContainer)

            let barWidth = self.headerBar.bounds.width > 40 ? self.headerBar.bounds.width : max(260, self.bounds.width)
            let maxWidth = max(140.0, barWidth - 20.0)
            let measuredTextW = ceil(self.statusBannerLabel.sizeThatFits(CGSize(width: maxWidth - 34.0, height: 22.0)).width)
            let expandedWidth = min(maxWidth, max(92.0, measuredTextW + 34.0))
            self.statusBannerHeightConstraint.constant = 22.0
            let statusItems = self.statusBarAccessoryViews()

            if self.isStatusBannerVisible {
                self.statusBannerWidthConstraint.constant = expandedWidth
                UIView.animate(
                    withDuration: 0.36,
                    delay: 0,
                    usingSpringWithDamping: 0.88,
                    initialSpringVelocity: 0.12,
                    options: [.curveEaseInOut, .beginFromCurrentState]
                ) {
                    self.headerBar.layoutIfNeeded()
                    self.statusBannerContainer.alpha = 1.0
                    self.statusBannerContainer.transform = .identity
                    self.statusBannerAccentView.alpha = 1.0
                    self.statusBannerLabel.alpha = 1.0
                }
            } else {
                self.isStatusBannerVisible = true
                self.statusBannerWidthConstraint.constant = 22.0
                self.statusBannerContainer.alpha = 0.0
                self.statusBannerContainer.transform = CGAffineTransform(scaleX: 0.72, y: 0.72)
                self.statusBannerAccentView.alpha = 0.0
                self.statusBannerLabel.alpha = 0.0
                self.headerBar.layoutIfNeeded()

                // Step 1: Smoothly hide current status bar elements first (not too fast)
                UIView.animate(
                    withDuration: 0.28,
                    delay: 0,
                    options: [.curveEaseInOut, .beginFromCurrentState]
                ) {
                    for view in statusItems {
                        view.alpha = 0.0
                        view.transform = CGAffineTransform(scaleX: 0.88, y: 0.88)
                    }
                }

                // Step 2: Dynamic Island pill appears at center and widens outward smoothly
                UIView.animate(
                    withDuration: 0.20,
                    delay: 0.20,
                    options: [.curveEaseOut, .beginFromCurrentState]
                ) {
                    guard self.statusBannerSequence == seq else { return }
                    self.statusBannerContainer.alpha = 1.0
                    self.statusBannerContainer.transform = .identity
                }

                UIView.animate(
                    withDuration: 0.48,
                    delay: 0.22,
                    usingSpringWithDamping: 0.88,
                    initialSpringVelocity: 0.10,
                    options: [.curveEaseInOut, .beginFromCurrentState]
                ) {
                    guard self.statusBannerSequence == seq else { return }
                    self.statusBannerWidthConstraint.constant = expandedWidth
                    self.headerBar.layoutIfNeeded()
                }

                UIView.animate(
                    withDuration: 0.24,
                    delay: 0.36,
                    options: [.curveEaseOut, .beginFromCurrentState]
                ) {
                    guard self.statusBannerSequence == seq else { return }
                    self.statusBannerAccentView.alpha = 1.0
                    self.statusBannerLabel.alpha = 1.0
                }
            }

            let holdDuration: TimeInterval = self.statusBannerIsError ? 3.5 : 2.8
            self.statusBannerTimer = Timer.scheduledTimer(withTimeInterval: holdDuration, repeats: false) { [weak self] _ in
                guard let self = self, self.statusBannerSequence == seq else { return }

                // Step 3: Fade content, shrink pill back to center, then smoothly restore status bar
                UIView.animate(
                    withDuration: 0.16,
                    delay: 0,
                    options: [.curveEaseIn, .beginFromCurrentState]
                ) {
                    guard self.statusBannerSequence == seq else { return }
                    self.statusBannerAccentView.alpha = 0.0
                    self.statusBannerLabel.alpha = 0.0
                }

                UIView.animate(
                    withDuration: 0.42,
                    delay: 0.04,
                    options: [.curveEaseInOut, .beginFromCurrentState]
                ) {
                    guard self.statusBannerSequence == seq else { return }
                    self.statusBannerWidthConstraint.constant = 22.0
                    self.headerBar.layoutIfNeeded()
                }

                UIView.animate(
                    withDuration: 0.18,
                    delay: 0.28,
                    options: [.curveEaseIn, .beginFromCurrentState]
                ) {
                    guard self.statusBannerSequence == seq else { return }
                    self.statusBannerContainer.alpha = 0.0
                    self.statusBannerContainer.transform = CGAffineTransform(scaleX: 0.72, y: 0.72)
                }

                UIView.animate(
                    withDuration: 0.34,
                    delay: 0.32,
                    options: [.curveEaseOut, .beginFromCurrentState],
                    animations: {
                        guard self.statusBannerSequence == seq else { return }
                        for view in statusItems {
                            view.alpha = 1.0
                            view.transform = .identity
                        }
                    },
                    completion: { _ in
                        if self.statusBannerSequence == seq {
                            self.isStatusBannerVisible = false
                        }
                    }
                )
            }
        }
    }

    private func startClockTimer() {
        updateClockAndBattery()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleBatteryLevelChanged),
            name: UIDevice.batteryLevelDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleBatteryLevelChanged),
            name: UIDevice.batteryStateDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleBatteryLevelChanged),
            name: Notification.Name.NSProcessInfoPowerStateDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppDidBecomeActiveForWiFi),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
        clockTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.updateClockAndBattery()
        }
    }

    @objc private func handleBatteryLevelChanged() {
        DispatchQueue.main.async { [weak self] in
            self?.updateClockAndBattery()
        }
    }

    @objc private func handleAppDidBecomeActiveForWiFi() {
        evaluateWiFiState(forceProbe: true)
    }

    private func currentBatteryFraction() -> Double {
        let level = UIDevice.current.batteryLevel
        return level >= 0 ? min(max(Double(level), 0.0), 1.0) : 0.85
    }

    private func updateClockAndBattery() {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        clockLabel.text = formatter.string(from: Date())

        let pctDouble = currentBatteryFraction()
        let bState = UIDevice.current.batteryState
        batteryView.setBatteryLevel(pctDouble, isCharging: (bState == .charging || bState == .full), animated: true)
        applyBatteryThemeColors(fraction: pctDouble)

        if currentWiFiState != .off, CACurrentMediaTime() - lastWiFiProbeTime >= 15.0 {
            evaluateWiFiState(forceProbe: true)
        }
    }

    private func startWiFiMonitoring() {
        let defMonitor = NWPathMonitor()
        defMonitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.latestDefaultPath = path
                self.evaluateWiFiState(forceProbe: true)
            }
        }
        defaultPathMonitor = defMonitor
        defMonitor.start(queue: wifiMonitorQueue)

        let wifiMon = NWPathMonitor(requiredInterfaceType: .wifi)
        wifiMon.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.latestWiFiPath = path
                self.evaluateWiFiState(forceProbe: true)
            }
        }
        wifiPathMonitor = wifiMon
        wifiMon.start(queue: wifiMonitorQueue)

        evaluateWiFiState(forceProbe: true)
    }

    private static func hasActiveWiFiInterfaceAddress() -> Bool {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return false }
        defer { freeifaddrs(ifaddr) }

        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let ptr = cursor {
            let interface = ptr.pointee
            let flags = Int32(interface.ifa_flags)
            let isUpAndRunning = (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING)
            if isUpAndRunning,
               let addr = interface.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_INET),
               let namePtr = interface.ifa_name {
                let name = String(cString: namePtr)
                if name == "en0" {
                    return true
                }
            }
            cursor = interface.ifa_next
        }
        return false
    }

    private func evaluateWiFiState(forceProbe: Bool = false) {
        let wifiPath = latestWiFiPath
        let defPath = latestDefaultPath
        let hasWiFiPath = (wifiPath?.status == .satisfied)
            || (wifiPath?.usesInterfaceType(.wifi) == true)
            || (defPath?.usesInterfaceType(.wifi) == true)
            || (wifiPath?.availableInterfaces.contains(where: { $0.type == .wifi }) == true)
        let isWiFiInterfaceUp = hasWiFiPath || Self.hasActiveWiFiInterfaceAddress()

        guard isWiFiInterfaceUp else {
            wifiProbeTask?.cancel()
            wifiProbeTask = nil
            let isCellular = (defPath?.usesInterfaceType(.cellular) == true && defPath?.status == .satisfied)
            applyWiFiState(isCellular ? .cellular : .off)
            return
        }

        let pathSatisfiedForWiFi = (wifiPath?.status == .satisfied)
            || (defPath?.usesInterfaceType(.wifi) == true && defPath?.status == .satisfied)
        if !pathSatisfiedForWiFi {
            wifiProbeTask?.cancel()
            wifiProbeTask = nil
            applyWiFiState(.noInternet)
            return
        }

        if currentWiFiState == .off {
            applyWiFiState(.connected)
        }
        probeWiFiInternet(force: forceProbe)
    }

    private func probeWiFiInternet(force: Bool) {
        let now = CACurrentMediaTime()
        if !force && (now - lastWiFiProbeTime) < 6.0 {
            return
        }
        lastWiFiProbeTime = now
        wifiProbeTask?.cancel()

        guard let url = URL(string: "https://captive.apple.com/hotspot-detect.html") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 3.0

        let task = wifiProbeSession.dataTask(with: request) { [weak self] _, response, error in
            DispatchQueue.main.async {
                guard let self = self, self.currentWiFiState != .off else { return }
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                if error == nil && (200...399).contains(code) {
                    self.applyWiFiState(.connected)
                } else {
                    self.applyWiFiState(.noInternet)
                }
            }
        }
        wifiProbeTask = task
        task.resume()
    }

    func updateAudioOutputIcon(isSpeaker: Bool, isHeadsetConnected: Bool) {
        audioOutputIcon.isSpeaker = isSpeaker
        audioOutputIcon.isHidden = !isHeadsetConnected
        audioOutputWidthConstraint?.constant = isHeadsetConnected ? 12 : 0
        audioOutputTrailingConstraint?.constant = isHeadsetConnected ? -5 : 0
    }

    private func applyWiFiState(_ state: IPodStatusWiFiState) {
        guard currentWiFiState != state || wifiView.wifiState != state else { return }
        currentWiFiState = state
        wifiView.wifiState = state
    }

    private func applyBatteryThemeColors(fraction: Double) {
        let state = UIDevice.current.batteryState
        let isChargingOrFull = (state == .charging || state == .full)
        let isFullPercent = (state == .full || fraction >= 0.995)
        let isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        let isLow = !isChargingOrFull && !isLowPowerMode && fraction <= 0.15

        let lowPowerOrange = UIColor(red: 1.0, green: 0.62, blue: 0.04, alpha: 1.0)
        let chargingAccent = theme.highlightTop
        let lowRed = UIColor(red: 0.92, green: 0.28, blue: 0.26, alpha: 1.0)

        let activeColor: UIColor?
        if isLowPowerMode {
            activeColor = lowPowerOrange
        } else if isChargingOrFull && !isFullPercent {
            activeColor = chargingAccent
        } else if isLow {
            activeColor = lowRed
        } else {
            activeColor = nil
        }

        if let tint = activeColor {
            batteryView.applyColors(
                trackColor: tint.withAlphaComponent(0.26),
                ringColor: tint,
                textColor: tint
            )
        } else if theme == .obsidian {
            batteryView.applyColors(
                trackColor: UIColor(white: 1.0, alpha: 0.24),
                ringColor: .white,
                textColor: .white
            )
        } else {
            batteryView.applyColors(
                trackColor: theme.primaryText.withAlphaComponent(0.20),
                ringColor: theme.primaryText,
                textColor: theme.primaryText
            )
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        headerSubtleTint.frame = headerBar.bounds
        updatePortraitVideoFrameLayout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let pvBounds = portraitVideoContainer.bounds
        if pvBounds.width > 1 && pvBounds.height > 1 {
            portraitVideoLayer.frame = pvBounds
        } else {
            portraitVideoLayer.frame = CGRect(
                x: 0,
                y: 0,
                width: portraitVideoWidthConstraint.constant,
                height: portraitVideoHeightConstraint.constant
            )
        }
        CATransaction.commit()
        artworkReflectionMask.frame = CGRect(x: 0, y: 0, width: 124, height: nowPlayingReflectionHeight)
        updateMenuRowHeightIfNeeded()
        if let layout = coverCollectionView.collectionViewLayout as? UICollectionViewFlowLayout {
            let itemW = currentCoverItemWidth
            let spacing = currentCoverItemSpacing
            if layout.itemSize.width != itemW || layout.minimumLineSpacing != spacing {
                layout.minimumLineSpacing = spacing
                layout.itemSize = CGSize(width: itemW, height: 184)
            }
            let sideInset = max(0, (bounds.width - layout.itemSize.width) / 2.0)
            layout.sectionInset = UIEdgeInsets(top: 0, left: sideInset, bottom: 0, right: sideInset)
        }
        applyCoverFlowTransforms()
        let curLyricsSize = lyricsContainerView.bounds.size
        if curLyricsSize.width > 20 && curLyricsSize.height > 20 && curLyricsSize != lastLyricsLayoutSize {
            lastLyricsLayoutSize = curLyricsSize
            if barMode == .lyrics && !nowPlayingContainer.isHidden {
                renderLyricSlots(animatedDirection: 0)
            }
        }
    }

    private func applyTheme() {
        backgroundColor = theme.screenBackground
        headerTitleLabel.textColor = theme.primaryText
        clockLabel.textColor = theme.primaryText

        if theme == .obsidian {
            headerSubtleTint.colors = [UIColor(white: 1.0, alpha: 0.06).cgColor, UIColor.clear.cgColor]
            wifiView.iconColor = .white
            audioOutputIcon.iconColor = .white
            playStateIcon.iconColor = .white
            coverLoadingSpinner.color = .white
        } else if theme == .glacier {
            headerSubtleTint.colors = [UIColor(white: 0.0, alpha: 0.05).cgColor, UIColor.clear.cgColor]
            wifiView.iconColor = theme.primaryText
            audioOutputIcon.iconColor = theme.primaryText
            playStateIcon.iconColor = theme.primaryText
            coverLoadingSpinner.color = theme.primaryText
        } else {
            headerSubtleTint.colors = [UIColor(white: 0.0, alpha: 0.05).cgColor, UIColor.clear.cgColor]
            wifiView.iconColor = theme.primaryText
            audioOutputIcon.iconColor = theme.primaryText
            playStateIcon.iconColor = theme.primaryText
            coverLoadingSpinner.color = theme.primaryText
        }
        applyBatteryThemeColors(fraction: currentBatteryFraction())

        coverLoadingLabel.textColor = theme.secondaryText

        coverTitleLabel.textColor = theme.primaryText
        coverArtistLabel.textColor = theme.secondaryText
        trackIndexLabel.textColor = theme.secondaryText
        trackTitleLabel.textColor = theme.primaryText
        trackArtistLabel.textColor = theme.secondaryText
        videoTitleLabel.textColor = theme.primaryText
        videoChannelLabel.textColor = theme.secondaryText
        videoBadgeLabel.textColor = theme == .obsidian ? .white : theme.primaryText
        videoBadgeLabel.backgroundColor = theme == .obsidian ? UIColor(white: 1.0, alpha: 0.16) : UIColor(white: 0.0, alpha: 0.10)
        videoLoadingSpinner.color = .white
        applyVideoAudioOnlyTheme()
        elapsedLabel.textColor = theme.secondaryText
        remainingLabel.textColor = theme.secondaryText
        progressTrack.backgroundColor = theme == .obsidian ? UIColor(white: 0.28, alpha: 1.0) : UIColor(white: 0.78, alpha: 1.0)
        progressFill.backgroundColor = theme.activeAccentColor
        progressKnob.backgroundColor = theme.activeDeepAccentColor
        tableView.reloadData()
        coverCollectionView.reloadData()
        downloadStatusButton.applyTheme(theme)
        applyStatusBannerTheme()
        lyricStyledActiveByIndex.removeAll()
        instrumentalSpinnerView.setColor(theme.activeDeepAccentColor)
        renderLyricSlots(animatedDirection: 0)

        bootOverlayView.backgroundColor = theme.screenBackground
        bootAppleLogoView.tintColor = theme.bootAppleLogoColor
        modalView.applyTheme(theme)
        coverModalView.applyTheme(theme)
        tintModalView.applyTheme(theme)
    }

    func refreshAppearance() {
        applyTheme()
    }

    var isModalPresented: Bool {
        return !modalView.isHidden || !coverModalView.isHidden || !tintModalView.isHidden
    }

    func presentLCDTextInputModal(
        title: String,
        message: String?,
        placeholder: String,
        initialText: String = "",
        confirmTitle: String,
        cancelTitle: String = "Cancel",
        returnKeyType: UIReturnKeyType = .done,
        showButtons: Bool = true,
        hintText: String? = nil,
        secondaryTitle: String? = nil,
        onConfirm: @escaping (String) -> Void,
        onSecondary: ((String) -> Void)? = nil
    ) {
        dismissBootOverlayImmediatelyIfNeeded()
        bringSubviewToFront(modalView)
        var actions: [IPodLCDModalAction] = []
        var defaultFocus = 0
        if showButtons {
            actions = [
                IPodLCDModalAction(title: cancelTitle, style: .cancel, handler: nil),
                IPodLCDModalAction(title: confirmTitle, style: .primary) { text in
                    onConfirm(text ?? "")
                }
            ]
            defaultFocus = 1
            if let secondaryTitle = secondaryTitle, let onSecondary = onSecondary {
                actions = [
                    IPodLCDModalAction(title: confirmTitle, style: .primary) { text in
                        onConfirm(text ?? "")
                    },
                    IPodLCDModalAction(title: secondaryTitle, style: .cancel) { text in
                        onSecondary(text ?? "")
                    },
                    IPodLCDModalAction(title: cancelTitle, style: .cancel, handler: nil)
                ]
                defaultFocus = 0
            }
        }
        modalView.presentTextInput(
            title: title,
            message: message,
            placeholder: placeholder,
            initialText: initialText,
            returnKeyType: returnKeyType,
            actions: actions,
            defaultFocusIndex: defaultFocus,
            onKeyboardSubmit: { text in
                onConfirm(text ?? "")
            },
            hintText: hintText,
            onCancel: nil
        )
    }

    func presentLCDConfirmModal(
        title: String,
        message: String,
        confirmTitle: String,
        isDestructive: Bool = false,
        cancelTitle: String = "Cancel",
        showButtons: Bool = true,
        hintText: String? = nil,
        onCancel: (() -> Void)? = nil,
        onConfirm: @escaping () -> Void
    ) {
        dismissBootOverlayImmediatelyIfNeeded()
        bringSubviewToFront(modalView)
        let actions: [IPodLCDModalAction] = showButtons ? [
            IPodLCDModalAction(title: cancelTitle, style: .cancel, handler: nil),
            IPodLCDModalAction(title: confirmTitle, style: isDestructive ? .destructive : .primary) { _ in
                onConfirm()
            }
        ] : []
        modalView.presentConfirm(
            title: title,
            message: message,
            actions: actions,
            defaultFocusIndex: 0,
            onWheelConfirm: showButtons ? nil : onConfirm,
            hintText: hintText,
            onCancel: onCancel
        )
    }

    func presentLCDActionTilesModal(
        actions: [IPodLCDModalAction],
        defaultFocusIndex: Int = 0,
        onCancel: (() -> Void)? = nil
    ) {
        dismissBootOverlayImmediatelyIfNeeded()
        bringSubviewToFront(modalView)
        modalView.presentConfirm(
            title: "",
            message: nil,
            actions: actions,
            defaultFocusIndex: defaultFocusIndex,
            onWheelConfirm: nil,
            hintText: nil,
            onCancel: onCancel
        )
    }

    func presentLCDListPickerModal(
        title: String,
        message: String?,
        items: [String],
        secondaryTitle: String?,
        cancelTitle: String = "Cancel",
        showButtons: Bool = true,
        hintText: String? = nil,
        onCancel: (() -> Void)? = nil,
        onSelectItem: @escaping (Int) -> Void,
        onSecondary: (() -> Void)? = nil
    ) {
        dismissBootOverlayImmediatelyIfNeeded()
        bringSubviewToFront(modalView)
        var actions: [IPodLCDModalAction] = []
        if showButtons {
            if let secondaryTitle = secondaryTitle, let onSecondary = onSecondary {
                actions.append(IPodLCDModalAction(title: secondaryTitle, style: .primary) { _ in
                    onSecondary()
                })
            }
            actions.append(IPodLCDModalAction(title: cancelTitle, style: .cancel, handler: nil))
        }
        modalView.presentListPicker(
            title: title,
            message: message,
            items: items,
            actions: actions,
            hintText: hintText,
            onSelectItem: onSelectItem,
            onCancel: onCancel
        )
    }

    func presentPlaylistCoverModal(
        playlistName: String,
        artwork: UIImage?,
        onSelectColor: @escaping (IPodPlaylistColorPreset) -> Void,
        onPickPhoto: @escaping () -> Void,
        onRenamePlaylist: @escaping () -> Void,
        onClose: (() -> Void)? = nil
    ) {
        dismissBootOverlayImmediatelyIfNeeded()
        bringSubviewToFront(coverModalView)
        coverModalView.present(
            playlistName: playlistName,
            artwork: artwork,
            onSelectColor: onSelectColor,
            onPickPhoto: onPickPhoto,
            onRenamePlaylist: onRenamePlaylist,
            onClose: onClose
        )
    }

    func updatePlaylistCoverModalPreview(_ image: UIImage?) {
        coverModalView.updatePreviewArtwork(image)
    }

    func updatePlaylistCoverModalName(_ name: String, artwork: UIImage?) {
        coverModalView.updatePlaylistName(name, artwork: artwork)
    }

    func presentTintPickerModal(
        onSelectPreset: @escaping (String) -> Void,
        onPreviewCustom: @escaping (CGFloat, CGFloat, CGFloat) -> Void,
        onCommitCustom: @escaping (CGFloat, CGFloat, CGFloat) -> Void,
        onRestorePreview: @escaping (String, CGFloat, CGFloat, CGFloat) -> Void,
        onCancel: (() -> Void)? = nil
    ) {
        dismissBootOverlayImmediatelyIfNeeded()
        bringSubviewToFront(tintModalView)
        tintModalView.present(
            theme: theme,
            onSelectPreset: onSelectPreset,
            onPreviewCustom: onPreviewCustom,
            onCommitCustom: onCommitCustom,
            onRestorePreview: onRestorePreview,
            onCancel: onCancel
        )
    }

    func moveModalSelection(by steps: Int) {
        if !modalView.isHidden {
            modalView.moveSelection(by: steps)
            return
        }
        if !coverModalView.isHidden {
            coverModalView.moveSelection(by: steps)
            return
        }
        if !tintModalView.isHidden {
            tintModalView.moveSelection(by: steps)
        }
    }

    func stepModalHorizontally(by steps: Int) {
        if !modalView.isHidden {
            modalView.stepHorizontally(by: steps)
            return
        }
        if !coverModalView.isHidden {
            coverModalView.moveSelection(by: steps)
            return
        }
        if !tintModalView.isHidden {
            tintModalView.stepHorizontally(by: steps)
        }
    }

    func triggerFocusedModalAction() {
        if !modalView.isHidden {
            modalView.triggerFocusedAction()
            return
        }
        if !coverModalView.isHidden {
            coverModalView.triggerSelect()
            return
        }
        if !tintModalView.isHidden {
            tintModalView.triggerSelect()
        }
    }

    func dismissLCDModal(animated: Bool = true) {
        if !modalView.isHidden {
            modalView.dismiss(animated: animated, notifyCancel: true)
            return
        }
        if !coverModalView.isHidden {
            coverModalView.dismiss(animated: animated)
            return
        }
        if !tintModalView.isHidden {
            tintModalView.handleMenuPress()
        }
    }

    func playLaunchBootAnimation() {
        guard !isBootOverlayDismissed else { return }
        bringSubviewToFront(bootOverlayView)
        bootOverlayView.isHidden = false
        bootOverlayView.alpha = 1.0
        bootAppleLogoView.alpha = 0.0
        bootAppleLogoView.transform = CGAffineTransform(scaleX: 0.84, y: 0.84)

        // Phase 1: LCD backlight illuminates the classic Apple logo
        UIView.animate(
            withDuration: 0.28,
            delay: 0.02,
            usingSpringWithDamping: 0.84,
            initialSpringVelocity: 0.2,
            options: [.curveEaseOut]
        ) {
            guard !self.isBootOverlayDismissed else { return }
            self.bootAppleLogoView.alpha = 1.0
            self.bootAppleLogoView.transform = .identity
        }

        // Phase 2: Smooth cross-dissolve into the live menu
        tableView.alpha = 0.35
        tableView.transform = CGAffineTransform(scaleX: 0.985, y: 0.985)
        UIView.animate(
            withDuration: 0.34,
            delay: 0.44,
            options: [.curveEaseOut, .allowUserInteraction],
            animations: {
                guard !self.isBootOverlayDismissed else { return }
                self.bootOverlayView.alpha = 0.0
                self.bootAppleLogoView.alpha = 0.0
                self.bootAppleLogoView.transform = CGAffineTransform(scaleX: 1.08, y: 1.08)
                self.tableView.alpha = 1.0
                self.tableView.transform = .identity
            },
            completion: { _ in
                self.finishBootOverlayCleanup()
            }
        )
    }

    func dismissBootOverlayImmediatelyIfNeeded() {
        guard !isBootOverlayDismissed else { return }
        isBootOverlayDismissed = true
        UIView.animate(
            withDuration: 0.18,
            delay: 0,
            options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction],
            animations: {
                self.bootOverlayView.alpha = 0.0
                self.tableView.alpha = 1.0
                self.tableView.transform = .identity
            },
            completion: { _ in
                self.bootOverlayView.isHidden = true
                self.bootOverlayView.removeFromSuperview()
            }
        )
    }

    func skipLaunchBootOverlaySynchronously() {
        isBootOverlayDismissed = true
        bootOverlayView.isHidden = true
        bootOverlayView.alpha = 0.0
        bootOverlayView.removeFromSuperview()
        tableView.alpha = 1.0
        tableView.transform = .identity
    }

    private func finishBootOverlayCleanup() {
        isBootOverlayDismissed = true
        bootOverlayView.isHidden = true
        bootOverlayView.removeFromSuperview()
        tableView.alpha = 1.0
        tableView.transform = .identity
    }

    private func makeBootAppleLogoIcon(size: CGSize) -> UIImage? {
        UIGraphicsBeginImageContextWithOptions(size, false, 0)
        defer { UIGraphicsEndImageContext() }
        guard UIGraphicsGetCurrentContext() != nil else { return nil }

        let w = size.width
        let h = size.height
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            return CGPoint(x: w * x, y: h * y)
        }

        UIColor.white.setFill()

        // Leaf above top cleft
        let leaf = UIBezierPath()
        leaf.move(to: pt(0.49, 0.23))
        leaf.addCurve(to: pt(0.67, 0.04), controlPoint1: pt(0.50, 0.13), controlPoint2: pt(0.57, 0.05))
        leaf.addCurve(to: pt(0.49, 0.23), controlPoint1: pt(0.67, 0.14), controlPoint2: pt(0.59, 0.22))
        leaf.close()
        leaf.fill()

        // Classic Apple silhouette with right bite and balanced lobes
        let body = UIBezierPath()
        body.move(to: pt(0.50, 0.28))
        body.addCurve(to: pt(0.84, 0.36), controlPoint1: pt(0.61, 0.23), controlPoint2: pt(0.76, 0.24))
        body.addCurve(to: pt(0.87, 0.64), controlPoint1: pt(0.69, 0.43), controlPoint2: pt(0.69, 0.59))
        body.addCurve(to: pt(0.66, 0.94), controlPoint1: pt(0.84, 0.77), controlPoint2: pt(0.75, 0.93))
        body.addCurve(to: pt(0.50, 0.91), controlPoint1: pt(0.60, 0.95), controlPoint2: pt(0.55, 0.91))
        body.addCurve(to: pt(0.34, 0.94), controlPoint1: pt(0.45, 0.91), controlPoint2: pt(0.40, 0.95))
        body.addCurve(to: pt(0.13, 0.54), controlPoint1: pt(0.22, 0.92), controlPoint2: pt(0.13, 0.75))
        body.addCurve(to: pt(0.29, 0.25), controlPoint1: pt(0.13, 0.36), controlPoint2: pt(0.21, 0.27))
        body.addCurve(to: pt(0.50, 0.28), controlPoint1: pt(0.38, 0.23), controlPoint2: pt(0.44, 0.26))
        body.close()
        body.fill()

        return UIGraphicsGetImageFromCurrentImageContext()?.withRenderingMode(.alwaysTemplate)
    }

    private func captureContentSnapshotIfPossible(direction: Int) -> UIView? {
        guard direction != 0, bounds.width > 20, bounds.height > 40 else { return nil }
        guard !tableView.isHidden || !coverFlowContainer.isHidden || !nowPlayingContainer.isHidden else { return nil }

        activeTransitionSnapshot?.layer.removeAllAnimations()
        activeTransitionSnapshot?.removeFromSuperview()
        activeTransitionSnapshot = nil

        tableView.layer.removeAllAnimations()
        tableView.transform = .identity
        tableView.alpha = 1.0
        coverFlowContainer.layer.removeAllAnimations()
        coverFlowContainer.transform = .identity
        coverFlowContainer.alpha = 1.0
        nowPlayingContainer.layer.removeAllAnimations()
        nowPlayingContainer.transform = .identity
        nowPlayingContainer.alpha = 1.0

        layoutIfNeeded()
        let contentY = headerBar.frame.maxY
        let contentRect = CGRect(x: 0, y: contentY, width: bounds.width, height: max(1.0, bounds.height - contentY))
        guard let snap = resizableSnapshotView(from: contentRect, afterScreenUpdates: false, withCapInsets: .zero) else {
            return nil
        }
        snap.frame = contentRect
        snap.isUserInteractionEnabled = false
        return snap
    }

    private func performMenuSlideTransition(incomingView: UIView, snapshot: UIView?, direction: Int) {
        guard direction != 0, let snapshot = snapshot else {
            incomingView.transform = .identity
            incomingView.alpha = 1.0
            return
        }

        menuTransitionToken &+= 1
        let token = menuTransitionToken
        activeTransitionSnapshot = snapshot
        insertSubview(snapshot, belowSubview: headerBar)

        let w = max(bounds.width, 1.0)
        let sign: CGFloat = direction > 0 ? 1.0 : -1.0
        incomingView.transform = CGAffineTransform(translationX: sign * w * 0.72, y: 0)
        incomingView.alpha = 0.20

        UIView.animate(
            withDuration: 0.30,
            delay: 0,
            usingSpringWithDamping: 0.90,
            initialSpringVelocity: 0.18,
            options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState],
            animations: {
                snapshot.transform = CGAffineTransform(translationX: -sign * w * 0.42, y: 0)
                snapshot.alpha = 0.0
                incomingView.transform = .identity
                incomingView.alpha = 1.0
            },
            completion: { _ in
                snapshot.removeFromSuperview()
                if self.activeTransitionSnapshot === snapshot {
                    self.activeTransitionSnapshot = nil
                }
                if self.menuTransitionToken == token {
                    incomingView.transform = .identity
                    incomingView.alpha = 1.0
                }
            }
        )
    }

    func updatePlayState(isPlaying: Bool, hasActiveMedia: Bool? = nil) {
        let shouldShow = hasActiveMedia ?? isPlaying || (!playStateIcon.isHidden && hasActiveMedia == nil)
        playStateIcon.isHidden = !shouldShow
        playStateWidthConstraint?.constant = shouldShow ? 9 : 0
        playStateTrailingConstraint?.constant = shouldShow ? -6 : 0
        playStateIcon.isPlayingState = isPlaying
        isPlaybackRunningForLyrics = isPlaying
        if isPlaying {
            lastLyricsSyncTimestamp = CACurrentMediaTime()
        }
        updateCDDiscSpinState()
        updateLyricsDisplayLinkState()
    }

    private func computedMenuRowHeight() -> CGFloat {
        guard bounds.height > 80 else { return 40 }
        let available = bounds.height - 40.0
        let scale = window?.screen.scale ?? UIScreen.main.scale
        return max(36.0, floor((available / 5.0) * scale) / scale)
    }

    private func updateMenuRowHeightIfNeeded() {
        let target = computedMenuRowHeight()
        if abs(tableView.rowHeight - target) > 0.1 {
            tableView.rowHeight = target
            if !tableView.isHidden && !rows.isEmpty {
                tableView.reloadData()
                alignMenuScrollToSelection(animated: false)
            }
        }
    }

    func updateMenuRow(_ row: IPodMenuRow, at index: Int, animated: Bool) {
        guard !isCoverFlowActive, !tableView.isHidden, rows.indices.contains(index) else { return }
        rows[index] = row
        if let cell = tableView.cellForRow(at: IndexPath(row: index, section: 0)) as? IPodMenuCell {
            cell.configure(
                row: row,
                isSelected: index == selectedIndex,
                isModernSettings: isModernSettingsMenu,
                theme: theme,
                animated: animated
            )
        }
    }

    private func reconfigureVisibleMenuCells() {
        for cell in tableView.visibleCells {
            guard let ip = tableView.indexPath(for: cell),
                  rows.indices.contains(ip.row),
                  let menuCell = cell as? IPodMenuCell else { continue }
            menuCell.configure(
                row: rows[ip.row],
                isSelected: ip.row == selectedIndex,
                isModernSettings: isModernSettingsMenu,
                theme: theme
            )
        }
    }

    private func alignMenuScrollToSelection(animated: Bool) {
        guard !rows.isEmpty, tableView.bounds.height > 10 else { return }
        let rowH = tableView.rowHeight
        let visH = tableView.bounds.height
        let contentH = CGFloat(rows.count) * rowH
        let maxY = max(0, contentH - visH)
        let rowTop = CGFloat(selectedIndex) * rowH
        let rowBottom = rowTop + rowH
        let curY = tableView.contentOffset.y

        var targetY: CGFloat? = nil
        if rowTop < curY - 0.5 {
            targetY = max(0, rowTop)
        } else if rowBottom > curY + visH + 0.5 {
            targetY = min(maxY, rowBottom - visH)
        } else if curY > maxY + 0.5 {
            targetY = maxY
        }

        if let nextY = targetY {
            if animated {
                UIView.animate(
                    withDuration: 0.13,
                    delay: 0,
                    options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState],
                    animations: {
                        self.tableView.contentOffset = CGPoint(x: 0, y: nextY)
                    },
                    completion: { _ in
                        self.reconfigureVisibleMenuCells()
                    }
                )
            } else {
                tableView.contentOffset = CGPoint(x: 0, y: nextY)
            }
        }
    }

    func showMenu(title: String, items: [IPodMenuRow], selectedIndex: Int = 0, isModernSettings: Bool = false, showStreamingRefresh: Bool = false, transitionDirection: Int = 0) {
        let outgoingSnapshot = captureContentSnapshotIfPossible(direction: transitionDirection)
        stopSmoothScrollDisplayLink()
        hiddenCoverReturnIndex = nil
        coverLoadingSpinner.stopAnimating()
        coverLoadingStack.isHidden = true
        setBaseHeaderTitle(title, animated: transitionDirection != 0)
        self.rows = items
        self.selectedIndex = min(max(0, selectedIndex), max(0, items.count - 1))
        self.isModernSettingsMenu = isModernSettings
        self.isCoverFlowActive = false
        self.isCoverFlowOffline = false
        self.showPinnedCheckmark = false
        self.coverPinnedIds = []
        self.hiddenCoverReturnIndex = nil
        tableView.rowHeight = computedMenuRowHeight()
        nowPlayingContainer.isHidden = true
        updateCDDiscSpinState()
        updateLyricsDisplayLinkState()
        coverFlowContainer.isHidden = true
        tableView.isHidden = false
        tableView.reloadData()
        tableView.layoutIfNeeded()
        alignMenuScrollToSelection(animated: false)
        reconfigureVisibleMenuCells()
        performMenuSlideTransition(incomingView: tableView, snapshot: outgoingSnapshot, direction: transitionDirection)
    }

    private func syncCoverFlowLayoutMetrics() {
        guard let layout = coverCollectionView.collectionViewLayout as? UICollectionViewFlowLayout else { return }
        let targetW = currentCoverItemWidth
        let targetSpacing = currentCoverItemSpacing
        let targetSize = CGSize(width: targetW, height: 184)
        let sideInset = max(0, (bounds.width - targetW) / 2.0)
        if layout.itemSize != targetSize || layout.minimumLineSpacing != targetSpacing || layout.sectionInset.left != sideInset {
            layout.minimumLineSpacing = targetSpacing
            layout.itemSize = targetSize
            layout.sectionInset = UIEdgeInsets(top: 0, left: sideInset, bottom: 0, right: sideInset)
            layout.invalidateLayout()
        }
    }

    private func currentCoverFlowCenterFrame() -> CGRect {
        let centerIndexPath = IndexPath(item: self.selectedIndex, section: 0)
        if let cell = coverCollectionView.cellForItem(at: centerIndexPath) as? IPodCoverFlowCell {
            return cell.coverImageView.convert(cell.coverImageView.bounds, to: self)
        }
        let targetCenterX = bounds.width / 2.0
        let targetTopY: CGFloat = 28.0 + 4.0 + 6.0
        if isCoverVideoMode {
            return CGRect(x: targetCenterX - 89.0, y: targetTopY, width: 178.0, height: 100.0)
        }
        return CGRect(x: targetCenterX - 50.0, y: targetTopY, width: 100.0, height: 100.0)
    }

    func showCoverFlowLoading(title: String, loadingText: String = "Loading songs...", isVideoMode: Bool = false, transitionDirection: Int = 0) {
        let outgoingSnapshot = captureContentSnapshotIfPossible(direction: transitionDirection)
        stopSmoothScrollDisplayLink()
        setBaseHeaderTitle(title, animated: transitionDirection != 0)
        self.isCoverVideoMode = isVideoMode
        syncCoverFlowLayoutMetrics()
        coverTracks = []
        coverPlaylists = []
        coverItems = []
        hasLeadingSearch = false
        hasLeadingNewPlaylist = false
        hasLeadingPlaylists = false
        isCoverPlaylistMode = false
        isCoverPickerMode = false
        showPinnedCheckmark = false
        coverPickerSelectedIds = []
        coverPinnedIds = []
        hiddenCoverReturnIndex = nil
        selectedIndex = 0
        isCoverFlowActive = true
        isCoverFlowOffline = false

        nowPlayingContainer.isHidden = true
        updateCDDiscSpinState()
        updateLyricsDisplayLinkState()
        tableView.isHidden = true
        coverFlowContainer.isHidden = false
        coverFlowContainer.transform = .identity
        coverFlowContainer.alpha = 1.0

        coverCollectionView.alpha = 0.0
        coverCaptionStack.alpha = 0.0
        coverCollectionView.reloadData()

        coverLoadingLabel.text = loadingText
        coverLoadingStack.isHidden = false
        coverLoadingStack.alpha = 1.0
        coverLoadingSpinner.startAnimating()
        performMenuSlideTransition(incomingView: coverFlowContainer, snapshot: outgoingSnapshot, direction: transitionDirection)
    }

    func showCoverFlowNoInternet(title: String, isVideoMode: Bool = false, transitionDirection: Int = 0) {
        let outgoingSnapshot = captureContentSnapshotIfPossible(direction: transitionDirection)
        stopSmoothScrollDisplayLink()
        setBaseHeaderTitle(title, animated: transitionDirection != 0)
        self.isCoverVideoMode = isVideoMode
        syncCoverFlowLayoutMetrics()
        coverTracks = []
        coverPlaylists = []
        coverItems = []
        hasLeadingSearch = false
        hasLeadingNewPlaylist = false
        hasLeadingPlaylists = false
        isCoverPlaylistMode = false
        isCoverPickerMode = false
        showPinnedCheckmark = false
        coverPickerSelectedIds = []
        coverPinnedIds = []
        hiddenCoverReturnIndex = nil
        selectedIndex = 0
        isCoverFlowActive = true
        isCoverFlowOffline = true

        nowPlayingContainer.isHidden = true
        updateCDDiscSpinState()
        updateLyricsDisplayLinkState()
        tableView.isHidden = true
        coverFlowContainer.isHidden = false
        coverFlowContainer.transform = .identity
        coverFlowContainer.alpha = 1.0

        coverCollectionView.alpha = 0.0
        coverCaptionStack.alpha = 0.0
        coverCollectionView.reloadData()
        onActiveCoverImageChanged?(nil)

        coverLoadingSpinner.stopAnimating()
        coverLoadingLabel.numberOfLines = 0
        coverLoadingLabel.text = "No internet connection"
        coverLoadingStack.isHidden = false
        coverLoadingStack.alpha = 1.0
        performMenuSlideTransition(incomingView: coverFlowContainer, snapshot: outgoingSnapshot, direction: transitionDirection)
    }

    func showSongsCoverFlow(
        title: String,
        tracks: [IPodTrack],
        selectedIndex: Int = 0,
        animateFromNowPlaying: Bool = false,
        showStreamingRefresh: Bool = false,
        showTrailingRefresh: Bool = true,
        showPlaylistsCard: Bool = false,
        searchQuery: String? = nil,
        searchSubtitle: String = "Song title, artist, or album",
        refreshTitle: String = "Refresh",
        refreshSubtitle: String = "Reload latest songs",
        refreshUseBrowseIcon: Bool = false,
        leadingIsBrowse: Bool = false,
        isPickerMode: Bool = false,
        pickerSelectedTrackIds: Set<String> = [],
        pinnedTrackIds: Set<String> = [],
        showPinnedCheckmark: Bool = false,
        emptyTitle: String = "No Songs",
        emptySubtitle: String = "Sync music to Library/Documents",
        isVideoMode: Bool = false,
        videoPublishedBadges: [String: String] = [:],
        transitionDirection: Int = 0
    ) {
        let slideDir = animateFromNowPlaying ? 0 : transitionDirection
        let outgoingSnapshot = captureContentSnapshotIfPossible(direction: slideDir)
        stopSmoothScrollDisplayLink()
        let wasNowPlaying = !nowPlayingContainer.isHidden
        let wasLoading = !coverLoadingStack.isHidden
        let videoExitSnapshot = (animateFromNowPlaying && wasNowPlaying && isVideoMode)
            ? nowPlayingContainer.snapshotView(afterScreenUpdates: false)
            : nil
        let sourceArtworkFrame = artworkView.convert(artworkView.bounds, to: self)
        let sourceArtworkImage = artworkView.image

        setBaseHeaderTitle(title, animated: slideDir != 0)
        self.isCoverVideoMode = isVideoMode
        syncCoverFlowLayoutMetrics()
        self.coverTracks = tracks
        self.coverPlaylists = []
        self.videoPublishedBadges = videoPublishedBadges
        self.hasLeadingSearch = showStreamingRefresh
        self.hasLeadingNewPlaylist = false
        self.hasLeadingPlaylists = showPlaylistsCard && !showStreamingRefresh
        self.isCoverPlaylistMode = false
        self.isCoverPickerMode = isPickerMode
        self.showPinnedCheckmark = showPinnedCheckmark
        self.coverPickerSelectedIds = pickerSelectedTrackIds
        self.coverPinnedIds = pinnedTrackIds
        self.coverSearchSubtitle = searchSubtitle
        self.coverRefreshTitle = refreshTitle
        self.coverRefreshSubtitle = refreshSubtitle
        self.coverRefreshUseBrowseIcon = refreshUseBrowseIcon
        self.coverLeadingIsBrowse = leadingIsBrowse
        self.coverEmptyTitle = emptyTitle
        self.coverEmptySubtitle = emptySubtitle
        self.activeSearchQuery = searchQuery
        self.isCoverFlowOffline = false
        if showStreamingRefresh {
            if tracks.isEmpty {
                self.coverItems = showTrailingRefresh ? [.search, .refresh] : [.search]
            } else {
                self.coverItems = showTrailingRefresh
                    ? [.search] + tracks.map { .track($0) } + [.refresh]
                    : [.search] + tracks.map { .track($0) }
            }
        } else if showPlaylistsCard {
            self.coverItems = [.playlistsCard] + tracks.map { .track($0) }
        } else {
            self.coverItems = tracks.map { .track($0) }
        }

        presentCoverFlowItems(
            selectedIndex: selectedIndex,
            slideDir: slideDir,
            outgoingSnapshot: outgoingSnapshot,
            animateFromNowPlaying: animateFromNowPlaying,
            wasNowPlaying: wasNowPlaying,
            wasLoading: wasLoading,
            sourceArtworkFrame: sourceArtworkFrame,
            sourceArtworkImage: sourceArtworkImage,
            videoExitSnapshot: videoExitSnapshot
        )
    }

    func showPlaylistsCoverFlow(
        title: String = "Playlists",
        playlists: [IPodPlaylistGroup],
        selectedIndex: Int = 0,
        transitionDirection: Int = 0
    ) {
        let outgoingSnapshot = captureContentSnapshotIfPossible(direction: transitionDirection)
        stopSmoothScrollDisplayLink()
        setBaseHeaderTitle(title, animated: transitionDirection != 0)
        self.isCoverVideoMode = false
        syncCoverFlowLayoutMetrics()
        self.coverTracks = []
        self.coverPlaylists = playlists
        self.videoPublishedBadges = [:]
        self.hasLeadingSearch = false
        self.hasLeadingNewPlaylist = true
        self.hasLeadingPlaylists = false
        self.isCoverPlaylistMode = true
        self.isCoverPickerMode = false
        self.showPinnedCheckmark = false
        self.coverPickerSelectedIds = []
        self.coverPinnedIds = []
        self.hiddenCoverReturnIndex = nil
        self.coverEmptyTitle = "No Playlists"
        self.coverEmptySubtitle = "Create a playlist"
        self.activeSearchQuery = nil
        self.isCoverFlowOffline = false
        self.coverItems = [.newPlaylist] + playlists.map { .playlist($0) }

        presentCoverFlowItems(
            selectedIndex: selectedIndex,
            slideDir: transitionDirection,
            outgoingSnapshot: outgoingSnapshot,
            animateFromNowPlaying: false,
            wasNowPlaying: false,
            wasLoading: false,
            sourceArtworkFrame: .zero,
            sourceArtworkImage: nil
        )
    }

    func updateCoverTrackSelection(trackId: String, isSelected: Bool) {
        if isSelected {
            coverPickerSelectedIds.insert(trackId)
        } else {
            coverPickerSelectedIds.remove(trackId)
        }
        guard isCoverFlowActive, isCoverPickerMode,
              let tIdx = coverTracks.firstIndex(where: { $0.id == trackId }) else { return }
        let leadingOffset = (hasLeadingSearch || hasLeadingNewPlaylist) ? 1 : 0
        let itemIdx = tIdx + leadingOffset
        let ip = IndexPath(item: itemIdx, section: 0)
        if let cell = coverCollectionView.cellForItem(at: ip) as? IPodCoverFlowCell {
            cell.setSelectionOverlay(isSelected: isSelected, accentColor: theme.highlightTop, animated: true)
        }
    }

    private func presentCoverFlowItems(
        selectedIndex: Int,
        slideDir: Int,
        outgoingSnapshot: UIView?,
        animateFromNowPlaying: Bool,
        wasNowPlaying: Bool,
        wasLoading: Bool,
        sourceArtworkFrame: CGRect,
        sourceArtworkImage: UIImage?,
        videoExitSnapshot: UIView? = nil
    ) {
        self.selectedIndex = min(max(0, selectedIndex), max(0, coverItems.count - 1))
        self.isCoverFlowActive = true
        let shouldFlyBack = animateFromNowPlaying && wasNowPlaying && !coverItems.isEmpty && !isCoverVideoMode
        self.hiddenCoverReturnIndex = shouldFlyBack ? self.selectedIndex : nil

        nowPlayingContainer.isHidden = true
        updateCDDiscSpinState()
        updateLyricsDisplayLinkState()
        tableView.isHidden = true
        coverFlowContainer.isHidden = false
        coverFlowContainer.transform = .identity
        coverFlowContainer.alpha = 1.0

        coverLoadingSpinner.stopAnimating()
        coverLoadingStack.isHidden = true

        syncCoverFlowLayoutMetrics()
        setNeedsLayout()
        layoutIfNeeded()
        coverCollectionView.reloadData()
        coverCollectionView.layoutIfNeeded()

        let stepStride = currentCoverItemWidth + currentCoverItemSpacing
        targetCoverOffsetX = CGFloat(self.selectedIndex) * stepStride
        coverCollectionView.contentOffset = CGPoint(x: targetCoverOffsetX, y: 0)
        coverCollectionView.layoutIfNeeded()
        applyCoverFlowTransforms()

        if !coverItems.isEmpty {
            updateCoverFlowCaption(for: self.selectedIndex)
        } else {
            coverTitleLabel.text = coverEmptyTitle
            coverArtistLabel.text = coverEmptySubtitle
            onActiveCoverImageChanged?(nil)
        }

        if let exitSnap = videoExitSnapshot {
            exitSnap.frame = coverFlowContainer.frame
            addSubview(exitSnap)
            coverCollectionView.alpha = 0.0
            coverCaptionStack.alpha = 0.0
            UIView.animate(
                withDuration: 0.22,
                delay: 0,
                options: [.curveEaseOut, .beginFromCurrentState],
                animations: {
                    exitSnap.alpha = 0.0
                    self.coverCollectionView.alpha = 1.0
                    self.coverCaptionStack.alpha = 1.0
                },
                completion: { _ in
                    exitSnap.removeFromSuperview()
                    self.applyCoverFlowTransforms()
                }
            )
            return
        }

        if slideDir != 0 && !animateFromNowPlaying {
            coverCollectionView.alpha = 1.0
            coverCaptionStack.alpha = 1.0
            performMenuSlideTransition(incomingView: coverFlowContainer, snapshot: outgoingSnapshot, direction: slideDir)
            return
        }

        if wasLoading && !animateFromNowPlaying {
            coverCollectionView.alpha = 0.0
            coverCaptionStack.alpha = 0.0
            UIView.animate(withDuration: 0.28, delay: 0, options: [.curveEaseOut]) {
                self.coverCollectionView.alpha = 1.0
                self.coverCaptionStack.alpha = 1.0
            }
            return
        }

        coverCollectionView.alpha = 1.0
        coverCaptionStack.alpha = 1.0

        if shouldFlyBack {
            let exactTargetFrame = currentCoverFlowCenterFrame()

            let flyingCover = UIImageView(frame: sourceArtworkFrame)
            flyingCover.image = sourceArtworkImage ?? makeDefaultNoteArtwork()
            flyingCover.contentMode = .scaleAspectFill
            flyingCover.clipsToBounds = true
            flyingCover.layer.borderWidth = 0
            addSubview(flyingCover)

            let centerIndexPath = IndexPath(item: self.selectedIndex, section: 0)
            let centerCell = coverCollectionView.cellForItem(at: centerIndexPath) as? IPodCoverFlowCell
            let hasVisibleReflection = (centerCell?.reflectionImageView.isHidden == false)
            centerCell?.coverImageView.alpha = 0.0
            if hasVisibleReflection {
                centerCell?.reflectionClipHeightConstraint.constant = 76.0
                centerCell?.reflectionImageView.alpha = 0.34
                centerCell?.reflectionImageView.transform = CGAffineTransform(scaleX: 1.0, y: -1.0)
                centerCell?.setReflectionRevealed(false, animated: false)
            }
            coverCollectionView.alpha = 0.0
            coverCaptionStack.alpha = 0.0

            UIView.animate(
                withDuration: 0.30,
                delay: 0,
                options: [.curveEaseOut],
                animations: {
                    flyingCover.frame = exactTargetFrame
                    self.coverCollectionView.alpha = 1.0
                    self.coverCaptionStack.alpha = 1.0
                },
                completion: { _ in
                    self.hiddenCoverReturnIndex = nil
                    let settledCell = (self.coverCollectionView.cellForItem(at: centerIndexPath) as? IPodCoverFlowCell) ?? centerCell
                    settledCell?.coverImageView.alpha = 1.0
                    flyingCover.removeFromSuperview()
                    self.applyCoverFlowTransforms()
                    if let cell = settledCell, !cell.reflectionImageView.isHidden {
                        cell.setReflectionRevealed(true, animated: true)
                    }
                }
            )
        }
    }

    func removeCenteredCoverFlowSongsAfterDelete(updatedTracks: [IPodTrack]) {
        let removedItemIdx = selectedIndex
        coverTracks = updatedTracks
        let newItems: [CoverFlowItem] = hasLeadingPlaylists
            ? [.playlistsCard] + updatedTracks.map { CoverFlowItem.track($0) }
            : updatedTracks.map { CoverFlowItem.track($0) }
        let nextSel: Int
        if updatedTracks.isEmpty {
            nextSel = 0
        } else if hasLeadingPlaylists {
            nextSel = min(max(1, removedItemIdx), newItems.count - 1)
        } else {
            nextSel = min(removedItemIdx, newItems.count - 1)
        }
        performSmoothCoverFlowRemoval(
            atItemIndex: removedItemIdx,
            newItems: newItems,
            newSelectedIndex: nextSel
        )
    }

    func updateRadioSearchSelection(trackId: String, isSelected: Bool) {
        if isSelected {
            coverPinnedIds.insert(trackId)
        } else {
            coverPinnedIds.remove(trackId)
        }
        guard isCoverFlowActive, showPinnedCheckmark,
              let tIdx = coverTracks.firstIndex(where: { $0.id == trackId }) else { return }
        let leadingOffset = hasLeadingSearch ? 1 : 0
        let itemIdx = tIdx + leadingOffset
        let ip = IndexPath(item: itemIdx, section: 0)
        if let cell = coverCollectionView.cellForItem(at: ip) as? IPodCoverFlowCell {
            cell.setSelectionOverlay(isSelected: isSelected, accentColor: theme.highlightTop, animated: true)
        }
    }

    func removeCenteredCoverFlowRadioStation(updatedTracks: [IPodTrack]) {
        let removedItemIdx = selectedIndex
        coverTracks = updatedTracks
        let newItems: [CoverFlowItem] = [.search] + updatedTracks.map { .track($0) }
        let nextSel = updatedTracks.isEmpty ? 0 : min(max(1, removedItemIdx), newItems.count - 1)
        performSmoothCoverFlowRemoval(
            atItemIndex: removedItemIdx,
            newItems: newItems,
            newSelectedIndex: nextSel
        )
    }

    func removeCenteredCoverFlowStreamingAfterDelete(updatedTracks: [IPodTrack], showTrailingRefresh: Bool = true) {
        let removedItemIdx = selectedIndex
        coverTracks = updatedTracks
        let newItems: [CoverFlowItem] = showTrailingRefresh
            ? [.search] + updatedTracks.map { .track($0) } + [.refresh]
            : [.search] + updatedTracks.map { .track($0) }
        let nextSel = updatedTracks.isEmpty ? 0 : min(max(1, removedItemIdx), updatedTracks.count)
        performSmoothCoverFlowRemoval(
            atItemIndex: removedItemIdx,
            newItems: newItems,
            newSelectedIndex: nextSel
        )
    }

    func removeCenteredCoverFlowPlaylistsAfterDelete(updatedPlaylists: [IPodPlaylistGroup]) {
        let removedItemIdx = selectedIndex
        coverPlaylists = updatedPlaylists
        let newItems: [CoverFlowItem] = [.newPlaylist] + updatedPlaylists.map { .playlist($0) }
        let nextSel = updatedPlaylists.isEmpty ? 0 : min(max(1, removedItemIdx), newItems.count - 1)
        performSmoothCoverFlowRemoval(
            atItemIndex: removedItemIdx,
            newItems: newItems,
            newSelectedIndex: nextSel
        )
    }

    private func performSmoothCoverFlowRemoval(
        atItemIndex removedItemIdx: Int,
        newItems: [CoverFlowItem],
        newSelectedIndex: Int
    ) {
        guard isCoverFlowActive else { return }
        stopSmoothScrollDisplayLink()
        let oldItemsCount = coverItems.count
        coverItems = newItems
        selectedIndex = min(max(0, newSelectedIndex), max(0, newItems.count - 1))

        let deletedLastItem = (removedItemIdx >= newItems.count) || (oldItemsCount > 0 && newSelectedIndex < removedItemIdx)
        let stepStride = currentCoverItemWidth + currentCoverItemSpacing
        targetCoverOffsetX = CGFloat(selectedIndex) * stepStride

        setNeedsLayout()
        layoutIfNeeded()
        coverCollectionView.reloadData()
        coverCollectionView.contentOffset = CGPoint(x: targetCoverOffsetX, y: 0)
        coverCollectionView.layoutIfNeeded()
        applyCoverFlowTransforms()

        if !coverItems.isEmpty {
            updateCoverFlowCaption(for: selectedIndex)
        } else {
            coverTitleLabel.text = coverEmptyTitle
            coverArtistLabel.text = coverEmptySubtitle
            onActiveCoverImageChanged?(nil)
        }

        guard !newItems.isEmpty else {
            coverCaptionStack.alpha = 0.0
            UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseOut]) {
                self.coverCaptionStack.alpha = 1.0
            }
            return
        }

        // Slide neighboring items smoothly into the vacated slot from where they sat before deletion
        let shiftX: CGFloat = deletedLastItem ? -stepStride : stepStride
        var animatedCells: [UICollectionViewCell] = []
        for cell in coverCollectionView.visibleCells {
            guard let ip = coverCollectionView.indexPath(for: cell) else { continue }
            let shouldShift = deletedLastItem ? (ip.item <= selectedIndex) : (ip.item >= selectedIndex)
            if shouldShift {
                cell.contentView.transform = CGAffineTransform(translationX: shiftX, y: 0)
                if ip.item == selectedIndex {
                    cell.contentView.alpha = 0.72
                }
                animatedCells.append(cell)
            }
        }

        coverCaptionStack.alpha = 0.0
        UIView.animate(
            withDuration: 0.36,
            delay: 0,
            usingSpringWithDamping: 0.86,
            initialSpringVelocity: 0.18,
            options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState],
            animations: {
                for cell in animatedCells {
                    cell.contentView.transform = .identity
                    cell.contentView.alpha = 1.0
                }
                self.coverCaptionStack.alpha = 1.0
            }
        )
    }

    func updateCoverPlaylistArtwork(playlistId: String, image: UIImage?, name: String? = nil) {
        guard isCoverFlowActive, isCoverPlaylistMode,
              let pIdx = coverPlaylists.firstIndex(where: { $0.id == playlistId }) else { return }
        let old = coverPlaylists[pIdx]
        let resolvedName = name ?? old.name
        let updated = IPodPlaylistGroup(
            id: old.id,
            name: resolvedName,
            tracks: old.tracks,
            nativePlaylist: old.nativePlaylist,
            coverImage: image
        )
        coverPlaylists[pIdx] = updated
        let itemIdx = pIdx + (hasLeadingNewPlaylist ? 1 : 0)
        if coverItems.indices.contains(itemIdx) {
            coverItems[itemIdx] = .playlist(updated)
            let ip = IndexPath(item: itemIdx, section: 0)
            let displayImg = image ?? old.tracks.first?.artworkImage ?? makeDefaultNoteArtwork()
            if let cell = coverCollectionView.cellForItem(at: ip) as? IPodCoverFlowCell {
                cell.configure(image: displayImg, showReflection: true)
            }
            if itemIdx == selectedIndex {
                if let newName = name {
                    coverTitleLabel.text = newName
                }
                onActiveCoverImageChanged?(displayImg)
            }
        }
    }

    func updateCoverTrackArtwork(trackId: String, image: UIImage) {
        guard isCoverFlowActive else { return }
        if let tIdx = coverTracks.firstIndex(where: { $0.id == trackId }) {
            let old = coverTracks[tIdx]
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
            coverTracks[tIdx] = updated
            let leadingOffset = (hasLeadingSearch || hasLeadingNewPlaylist || hasLeadingPlaylists) ? 1 : 0
            let itemIdx = tIdx + leadingOffset
            if coverItems.indices.contains(itemIdx) {
                coverItems[itemIdx] = .track(updated)
                let ip = IndexPath(item: itemIdx, section: 0)
                if let cell = coverCollectionView.cellForItem(at: ip) as? IPodCoverFlowCell {
                    let picked = (isCoverPickerMode && coverPickerSelectedIds.contains(trackId))
                        || (showPinnedCheckmark && coverPinnedIds.contains(trackId))
                    let badge = coverVideoBadge(for: updated)
                    let dateBadge = isCoverVideoMode ? videoPublishedBadges[updated.id] : nil
                    cell.configure(
                        image: image,
                        showReflection: true,
                        isPickerSelected: picked,
                        accentColor: theme.highlightTop,
                        videoBadgeText: badge.text,
                        isLiveBadge: badge.isLive,
                        liveBadgeColor: theme.highlightBottom,
                        isVideoAspect: isCoverVideoMode,
                        videoDateText: dateBadge
                    )
                }
                if itemIdx == selectedIndex {
                    onActiveCoverImageChanged?(image)
                }
            }
        }
    }

    private func startSmoothScrollDisplayLink() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(stepSmoothCoverScroll))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopSmoothScrollDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func stepSmoothCoverScroll() {
        guard isCoverFlowActive else {
            stopSmoothScrollDisplayLink()
            return
        }
        let currentX = coverCollectionView.contentOffset.x
        let diff = targetCoverOffsetX - currentX
        if abs(diff) < 0.4 {
            coverCollectionView.contentOffset = CGPoint(x: targetCoverOffsetX, y: 0)
            applyCoverFlowTransforms()
            stopSmoothScrollDisplayLink()
            triggerCenterCoverSpringSettle()
        } else {
            coverCollectionView.contentOffset = CGPoint(x: currentX + diff * 0.36, y: 0)
            applyCoverFlowTransforms()
        }
    }

    private func triggerCenterCoverSpringSettle() {
        let indexPath = IndexPath(item: selectedIndex, section: 0)
        guard let cell = coverCollectionView.cellForItem(at: indexPath) as? IPodCoverFlowCell else { return }
        UIView.animate(withDuration: 0.12, delay: 0, options: [.curveEaseOut, .allowUserInteraction], animations: {
            cell.coverImageView.transform = CGAffineTransform(scaleX: 1.05, y: 1.05)
            cell.reflectionClipView.transform = CGAffineTransform(scaleX: 1.05, y: 1.05)
        }, completion: { _ in
            UIView.animate(
                withDuration: 0.22,
                delay: 0,
                usingSpringWithDamping: 0.65,
                initialSpringVelocity: 0.6,
                options: [.curveEaseOut, .allowUserInteraction],
                animations: {
                    cell.coverImageView.transform = .identity
                    cell.reflectionClipView.transform = .identity
                }
            )
        })
    }

    func moveSelection(by delta: Int) {
        guard nowPlayingContainer.isHidden else { return }

        if isCoverFlowActive {
            guard !coverItems.isEmpty else { return }
            if let hiddenIdx = hiddenCoverReturnIndex {
                hiddenCoverReturnIndex = nil
                if let cell = coverCollectionView.cellForItem(at: IndexPath(item: hiddenIdx, section: 0)) as? IPodCoverFlowCell {
                    cell.coverImageView.alpha = 1.0
                    if !cell.reflectionImageView.isHidden {
                        cell.reflectionClipHeightConstraint.constant = 76.0
                        cell.reflectionClipView.transform = .identity
                        cell.reflectionImageView.transform = CGAffineTransform(scaleX: 1.0, y: -1.0)
                        cell.reflectionImageView.alpha = 0.34
                        cell.setReflectionRevealed(true, animated: false)
                    }
                }
            }
            let next = min(max(0, selectedIndex + delta), coverItems.count - 1)
            if next != selectedIndex {
                selectedIndex = next
                let stepStride = currentCoverItemWidth + currentCoverItemSpacing
                targetCoverOffsetX = CGFloat(selectedIndex) * stepStride
                updateCoverFlowCaption(for: selectedIndex)
                startSmoothScrollDisplayLink()
            }
            return
        }

        guard !rows.isEmpty else { return }
        let next = min(max(0, selectedIndex + delta), rows.count - 1)
        if next != selectedIndex {
            selectedIndex = next
            reconfigureVisibleMenuCells()
            alignMenuScrollToSelection(animated: true)
            reconfigureVisibleMenuCells()
        }
    }

    private func updateCoverFlowCaption(for index: Int) {
        guard coverItems.indices.contains(index) else { return }
        switch coverItems[index] {
        case .track(let track):
            coverTitleLabel.text = track.title
            coverArtistLabel.text = track.artist
            onActiveCoverImageChanged?(track.artworkImage)
        case .playlist(let group):
            coverTitleLabel.text = group.name
            let count = group.tracks.count
            coverArtistLabel.text = "\(count) song\(count == 1 ? "" : "s")"
            onActiveCoverImageChanged?(group.coverImage ?? group.tracks.first?.artworkImage)
        case .playlistsCard:
            coverTitleLabel.text = "Playlists"
            coverArtistLabel.text = "View & manage playlists"
            onActiveCoverImageChanged?(nil)
        case .newPlaylist:
            coverTitleLabel.text = "New Playlist"
            coverArtistLabel.text = "Create a new playlist"
            onActiveCoverImageChanged?(nil)
        case .search:
            if let q = activeSearchQuery, !q.isEmpty {
                coverTitleLabel.text = q
                coverArtistLabel.text = "Search results"
            } else if coverLeadingIsBrowse {
                coverTitleLabel.text = "Browse"
                coverArtistLabel.text = coverSearchSubtitle
            } else {
                coverTitleLabel.text = "Search"
                coverArtistLabel.text = coverSearchSubtitle
            }
            onActiveCoverImageChanged?(nil)
        case .refresh:
            coverTitleLabel.text = coverRefreshTitle
            coverArtistLabel.text = coverRefreshSubtitle
            onActiveCoverImageChanged?(nil)
        }
    }

    private func applyCoverFlowTransforms() {
        guard isCoverFlowActive else { return }
        let centerX = coverCollectionView.contentOffset.x + coverCollectionView.bounds.width / 2.0
        let stepStride = currentCoverItemWidth + currentCoverItemSpacing

        for cell in coverCollectionView.visibleCells {
            applyCoverFlowTransform(for: cell, centerX: centerX, stepStride: stepStride)
        }
    }

    private func applyCoverFlowTransform(for cell: UICollectionViewCell, centerX: CGFloat? = nil, stepStride: CGFloat? = nil) {
        let resolvedCenterX = centerX ?? (coverCollectionView.contentOffset.x + coverCollectionView.bounds.width / 2.0)
        let resolvedStride = stepStride ?? (currentCoverItemWidth + currentCoverItemSpacing)
        let distance = cell.center.x - resolvedCenterX
        let slotOffset = max(-3.6, min(3.6, distance / resolvedStride))
        let absSlot = abs(slotOffset)
        let sign: CGFloat = slotOffset >= 0 ? 1.0 : -1.0

        var transform = CATransform3DIdentity
        transform.m34 = -1.0 / 360.0

        let angle: CGFloat
        if absSlot < 0.20 {
            angle = -slotOffset * 2.2
        } else {
            angle = -sign * min(.pi / 2.35, 0.84 + (absSlot - 0.20) * 0.10)
        }

        let scale = max(0.76, 1.0 - (absSlot * 0.065))

        let pullIn: CGFloat
        if absSlot <= 1.0 {
            pullIn = sign * absSlot * 16.0
        } else {
            pullIn = sign * (16.0 + (absSlot - 1.0) * 6.5)
        }

        transform = CATransform3DTranslate(transform, pullIn, 0, -absSlot * 24.0)
        transform = CATransform3DRotate(transform, angle, 0, 1, 0)
        transform = CATransform3DScale(transform, scale, scale, 1.0)

        cell.layer.transform = transform
        cell.layer.zPosition = 200 - (absSlot * 30)
        cell.alpha = absSlot > 3.25 ? max(0, 1.0 - (absSlot - 3.25) * 2.5) : 1.0
    }

    func updateNowPlayingTrackIndex(_ index: Int, total: Int) {
        if isVideoTrackActive {
            trackIndexLabel.text = isVideoAudioOnlyActive ? "Audio Only • \(index + 1) of \(total)" : "\(index + 1) of \(total)"
        } else {
            trackIndexLabel.text = "\(index + 1) of \(total)"
        }
    }

    func freezePortraitVideoFrameForLockTransition() {
        clearFrozenPortraitVideoFrame()
        guard !portraitVideoContainer.isHidden,
              portraitVideoContainer.bounds.width > 1,
              portraitVideoContainer.bounds.height > 1 else {
            return
        }
        if let snap = portraitVideoContainer.snapshotView(afterScreenUpdates: false) {
            snap.frame = portraitVideoContainer.bounds
            snap.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            portraitVideoContainer.addSubview(snap)
            lockFreezeSnapshotView = snap
        }
    }

    func clearFrozenPortraitVideoFrame() {
        lockFreezeSnapshotView?.removeFromSuperview()
        lockFreezeSnapshotView = nil
    }

    func updateVideoPresentationState(isVideo: Bool, audioOnly: Bool, qualityLabel: String? = nil) {
        if !audioOnly || !isVideo {
            clearFrozenPortraitVideoFrame()
        }
        isVideoTrackActive = isVideo
        isVideoAudioOnlyActive = audioOnly
        if let q = qualityLabel, !q.isEmpty {
            portraitVideoQualityText = q
        }
        applyNowPlayingVideoVisibility()
        if isVideo && !nowPlayingContainer.isHidden {
            nowPlayingContainer.layoutIfNeeded()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let pvBounds = portraitVideoContainer.bounds
            if pvBounds.width > 1 && pvBounds.height > 1 {
                portraitVideoLayer.frame = pvBounds
            }
            CATransaction.commit()
            setBaseHeaderTitle(headerTitle(for: barMode), animated: false)
        } else if !nowPlayingContainer.isHidden {
            setBaseHeaderTitle(headerTitle(for: barMode), animated: false)
        }
    }

    func updatePortraitVideoAspectRatio(_ ratio: CGFloat) {
        let clamped = min(max(ratio, 0.42), 2.8)
        guard abs(clamped - portraitVideoAspectRatio) > 0.005 else { return }
        portraitVideoAspectRatio = clamped
        updatePortraitVideoFrameLayout()
        if isVideoTrackActive && !nowPlayingContainer.isHidden {
            UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                self.nowPlayingContainer.layoutIfNeeded()
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.portraitVideoLayer.frame = self.portraitVideoContainer.bounds
                CATransaction.commit()
            }
        }
    }

    private func updatePortraitVideoFrameLayout() {
        let cw = nowPlayingContainer.bounds.width
        let ch = nowPlayingContainer.bounds.height
        guard cw > 40, ch > 60 else { return }

        let sideInset: CGFloat = 18.0
        let topInset: CGFloat = 6.0
        let progressReserve: CGFloat = 35.0
        let maxW = max(80.0, cw - sideInset * 2.0)
        let maxH = max(60.0, ch - topInset - progressReserve)
        let labelBlockNeeded: CGFloat = 24.0

        let effectiveAspect: CGFloat = isVideoAudioOnlyActive ? (16.0 / 9.0) : portraitVideoAspectRatio
        let fullWidthH = maxW / effectiveAspect

        let targetW: CGFloat
        let targetH: CGFloat
        let showMetadataLabels: Bool

        if fullWidthH <= (maxH - labelBlockNeeded) {
            targetW = maxW
            targetH = fullWidthH
            showMetadataLabels = true
        } else {
            showMetadataLabels = false
            if (maxW / effectiveAspect) <= maxH {
                targetW = maxW
                targetH = maxW / effectiveAspect
            } else {
                targetH = maxH
                targetW = maxH * effectiveAspect
            }
        }

        let usableBottomY = ch - progressReserve
        let targetTopY = showMetadataLabels
            ? topInset
            : (topInset + max(0, (usableBottomY - topInset - targetH) * 0.5))
        let targetCenterYOffset = (targetTopY + targetH * 0.5) - (ch * 0.5)

        portraitVideoWidthConstraint.constant = targetW
        portraitVideoHeightConstraint.constant = targetH
        portraitVideoCenterYConstraint.constant = targetCenterYOffset
        isPortraitVideoMetadataHidden = !showMetadataLabels

        let shouldShowLabels = isVideoTrackActive && showMetadataLabels
        videoTitleLabel.isHidden = !shouldShowLabels
        videoChannelLabel.isHidden = true
        videoBadgeLabel.isHidden = true
    }

    func setVideoBuffering(_ buffering: Bool) {
        if buffering && isVideoTrackActive && !isVideoAudioOnlyActive {
            portraitVideoContainer.bringSubviewToFront(videoLoadingSpinner)
            videoLoadingSpinner.isHidden = false
            videoLoadingSpinner.startAnimating()
            if videoPosterImageView.image != nil {
                videoPosterImageView.alpha = 0.42
            }
        } else {
            videoLoadingSpinner.stopAnimating()
            videoLoadingSpinner.isHidden = true
            if videoPosterImageView.alpha > 0.01 {
                UIView.animate(withDuration: 0.16, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                    self.videoPosterImageView.alpha = 0.0
                }
            }
        }
    }

    private func applyVideoAudioOnlyTheme() {
        guard isVideoTrackActive && isVideoAudioOnlyActive else {
            portraitVideoContainer.backgroundColor = .black
            audioOnlyIconView.isHidden = true
            portraitVideoLayer.isHidden = false
            return
        }
        portraitVideoLayer.isHidden = true
        audioOnlyIconView.isHidden = false
        switch theme {
        case .obsidian:
            portraitVideoContainer.backgroundColor = UIColor(red: 0.16, green: 0.17, blue: 0.20, alpha: 1.0)
            audioOnlyIconView.tintColor = UIColor(white: 0.78, alpha: 1.0)
        case .sandstone:
            portraitVideoContainer.backgroundColor = UIColor(red: 0.82, green: 0.77, blue: 0.68, alpha: 1.0)
            audioOnlyIconView.tintColor = UIColor(red: 0.34, green: 0.25, blue: 0.16, alpha: 1.0)
        case .glacier:
            portraitVideoContainer.backgroundColor = UIColor(red: 0.84, green: 0.86, blue: 0.90, alpha: 1.0)
            audioOnlyIconView.tintColor = UIColor(white: 0.32, alpha: 1.0)
        }
    }

    private func makeAudioOnlyHeadphonesIcon(size: CGSize) -> UIImage? {
        UIGraphicsBeginImageContextWithOptions(size, false, 0)
        defer { UIGraphicsEndImageContext() }
        guard let ctx = UIGraphicsGetCurrentContext() else { return nil }
        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.setLineCap(.round)
        ctx.setLineWidth(3.2)

        let c = CGPoint(x: size.width * 0.5, y: size.height * 0.52)
        let r = size.width * 0.32
        ctx.addArc(center: c, radius: r, startAngle: .pi, endAngle: 0, clockwise: false)
        ctx.strokePath()

        // Left & right ear cups
        let cupW = size.width * 0.14
        let cupH = size.height * 0.28
        let cupY = size.height * 0.49
        let leftCup = UIBezierPath(roundedRect: CGRect(x: size.width * 0.14, y: cupY, width: cupW, height: cupH), cornerRadius: cupW * 0.45)
        let rightCup = UIBezierPath(roundedRect: CGRect(x: size.width * 0.72, y: cupY, width: cupW, height: cupH), cornerRadius: cupW * 0.45)
        leftCup.fill()
        rightCup.fill()

        // Subtle inner equalizer wave bars
        ctx.setLineWidth(2.6)
        let barXs: [(CGFloat, CGFloat)] = [
            (0.39, 0.14),
            (0.50, 0.26),
            (0.61, 0.14)
        ]
        for (xf, hFrac) in barXs {
            let x = size.width * xf
            let halfH = size.height * hFrac * 0.5
            let midY = size.height * 0.62
            ctx.move(to: CGPoint(x: x, y: midY - halfH))
            ctx.addLine(to: CGPoint(x: x, y: midY + halfH))
        }
        ctx.strokePath()

        return UIGraphicsGetImageFromCurrentImageContext()?.withRenderingMode(.alwaysTemplate)
    }

    private func applyNowPlayingVideoVisibility() {
        let showVideoFrame = isVideoTrackActive
        portraitVideoContainer.isHidden = !showVideoFrame
        updatePortraitVideoFrameLayout()
        videoTitleLabel.isHidden = !showVideoFrame || isPortraitVideoMetadataHidden
        videoChannelLabel.isHidden = true
        videoBadgeLabel.isHidden = true
        videoBadgeLabel.text = nil
        applyVideoAudioOnlyTheme()

        let showMusicLayout = !showVideoFrame
        artworkView.isHidden = !showMusicLayout
        artworkReflectionClipView.isHidden = !showMusicLayout
        trackTitleLabel.isHidden = !showMusicLayout
        if showVideoFrame {
            cdDiscView.isHidden = true
            lyricsContainerView.isHidden = true
            trackArtistLabel.isHidden = true
            trackIndexLabel.isHidden = true
            downloadStatusButton.isHidden = true
        } else {
            let isLyrics = (barMode == .lyrics)
            trackArtistLabel.isHidden = isLyrics
            trackIndexLabel.isHidden = isLyrics
            downloadStatusButton.isHidden = isLyrics || !isCurrentTrackStreaming
            lyricsContainerView.isHidden = !isLyrics
            cdDiscView.isHidden = !isLyrics
        }
    }

    func updateNowPlayingArtwork(_ image: UIImage) {
        artworkView.image = image
        artworkReflectionView.image = image
        cdDiscView.updateArtwork(image)
        if isVideoTrackActive {
            videoPosterImageView.image = image
            if videoLoadingSpinner.isAnimating && !isVideoAudioOnlyActive {
                videoPosterImageView.alpha = 0.42
            }
        }
        onActiveCoverImageChanged?(image)
    }

    private func updateCDDiscSpinState() {
        let shouldSpin = (barMode == .lyrics) && !nowPlayingContainer.isHidden && isPlaybackRunningForLyrics && !isRetractingCD && !cdRetractedBeforeTrackChange
        cdDiscView.setSpinning(shouldSpin)
    }

    func retractCDForTrackChange(completion: @escaping () -> Void) {
        guard !nowPlayingContainer.isHidden, barMode == .lyrics else {
            cdRetractedBeforeTrackChange = false
            isRetractingCD = false
            pendingCDRetractCompletion = nil
            completion()
            return
        }
        if isRetractingCD {
            pendingCDRetractCompletion = completion
            return
        }
        if cdRetractedBeforeTrackChange || cdDiscView.isHidden || cdDiscCenterXConstraint.constant <= 1.0 {
            cdRetractedBeforeTrackChange = true
            cdDiscCenterXConstraint.constant = 0.0
            cdDiscView.isHidden = true
            cdDiscView.alpha = 0.0
            completion()
            return
        }

        trackTransitionToken &+= 1
        let token = trackTransitionToken
        isRetractingCD = true
        cdRetractedBeforeTrackChange = false
        pendingCDRetractCompletion = completion
        cdDiscView.setSpinning(false)

        nowPlayingContainer.insertSubview(cdDiscView, belowSubview: artworkView)
        nowPlayingContainer.layoutIfNeeded()
        cdDiscCenterXConstraint.constant = 0.0
        UIView.animate(
            withDuration: 0.25,
            delay: 0,
            options: [.curveEaseInOut, .beginFromCurrentState],
            animations: {
                self.nowPlayingContainer.layoutIfNeeded()
                self.cdDiscView.alpha = 0.0
            },
            completion: { _ in
                self.isRetractingCD = false
                let cb = self.pendingCDRetractCompletion
                self.pendingCDRetractCompletion = nil
                guard self.trackTransitionToken == token,
                      !self.nowPlayingContainer.isHidden else { return }
                self.cdRetractedBeforeTrackChange = true
                self.cdDiscView.isHidden = true
                cb?()
            }
        )
    }

    func showNowPlaying(
        track: IPodTrack,
        index: Int,
        total: Int,
        transitionDirection: Int = 0,
        animateFromCoverFlow: Bool = false,
        animateFromMenu: Bool = false
    ) {
        let wasCoverFlow = isCoverFlowActive && !coverFlowContainer.isHidden
        let wasNowPlaying = !nowPlayingContainer.isHidden
        let isNextTrackVideo = track.id.hasPrefix("ytvideo_")
        let sourceCoverFrame = wasCoverFlow ? currentCoverFlowCenterFrame() : .zero
        let shouldSlideFromMenu = animateFromMenu && !wasCoverFlow && nowPlayingContainer.isHidden
        let outgoingSnapshot = shouldSlideFromMenu ? captureContentSnapshotIfPossible(direction: 1) : nil
        let videoCoverFlowSnapshot = (animateFromCoverFlow && wasCoverFlow && isNextTrackVideo)
            ? coverFlowContainer.snapshotView(afterScreenUpdates: false)
            : nil
        let previousArtworkImage = artworkView.image
        let isSwitchingTrackInPlace = wasNowPlaying && !wasCoverFlow && !shouldSlideFromMenu && transitionDirection != 0 && lastDisplayedTrackId != nil && lastDisplayedTrackId != track.id

        let wasPreRetracted = cdRetractedBeforeTrackChange
        cdRetractedBeforeTrackChange = false
        isRetractingCD = false
        pendingCDRetractCompletion = nil

        trackTransitionToken &+= 1
        let transitionToken = trackTransitionToken

        stopSmoothScrollDisplayLink()
        hiddenCoverReturnIndex = nil
        coverLoadingSpinner.stopAnimating()
        coverLoadingStack.isHidden = true
        setBaseHeaderTitle(headerTitle(for: barMode), animated: shouldSlideFromMenu)
        tableView.isHidden = true
        coverFlowContainer.isHidden = true
        isCoverFlowActive = false
        isCoverFlowOffline = false
        nowPlayingContainer.isHidden = false
        nowPlayingContainer.transform = .identity
        nowPlayingContainer.alpha = 1.0

        trackTitleLabel.text = track.title
        trackArtistLabel.text = track.artist
        videoTitleLabel.text = track.title
        videoChannelLabel.text = track.artist
        isVideoTrackActive = track.id.hasPrefix("ytvideo_")
        isLiveTrackMode = track.id.hasPrefix("radio_")
        if isLiveTrackMode {
            trackIndexLabel.text = "Live Radio"
        } else if isVideoTrackActive {
            trackIndexLabel.text = isVideoAudioOnlyActive ? "Audio Only • \(index + 1) of \(total)" : "\(index + 1) of \(total)"
        } else {
            trackIndexLabel.text = "\(index + 1) of \(total)"
        }
        applyNowPlayingVideoVisibility()

        let isLyricsMode = (barMode == .lyrics) && !isVideoTrackActive
        let targetReflectionAlpha: CGFloat = isLyricsMode ? 0.18 : 0.28
        let nextImage = track.artworkImage ?? makeDefaultNoteArtwork()

        if !isSwitchingTrackInPlace {
            applyLyricsLayout(active: isLyricsMode, animated: false)
            artworkView.transform = .identity
            artworkView.alpha = 1.0
            artworkView.image = nextImage
            artworkReflectionClipView.transform = .identity
            artworkReflectionClipHeightConstraint.constant = nowPlayingReflectionHeight
            artworkReflectionView.transform = CGAffineTransform(scaleX: 1.0, y: -1.0)
            artworkReflectionView.image = nextImage
            setNowPlayingReflectionRevealed(true, animated: false)
            cdDiscView.updateArtwork(nextImage)
            if lastDisplayedTrackId != track.id {
                cdDiscView.resetRotation()
            }
            updateCDDiscSpinState()
        }
        if isVideoTrackActive {
            videoPosterImageView.image = track.artworkImage
            videoPosterImageView.alpha = (!isVideoAudioOnlyActive && track.artworkImage != nil) ? 0.42 : 0.0
        } else {
            videoPosterImageView.image = nil
            videoPosterImageView.alpha = 0.0
        }
        onActiveCoverImageChanged?(track.artworkImage)

        if animateFromCoverFlow && wasCoverFlow && isVideoTrackActive {
            layoutIfNeeded()
            if let snap = videoCoverFlowSnapshot {
                snap.frame = nowPlayingContainer.frame
                addSubview(snap)
                UIView.animate(
                    withDuration: 0.20,
                    delay: 0,
                    options: [.curveEaseOut, .beginFromCurrentState],
                    animations: {
                        snap.alpha = 0.0
                    },
                    completion: { _ in
                        snap.removeFromSuperview()
                    }
                )
            }
            portraitVideoContainer.transform = .identity
            portraitVideoContainer.alpha = 0.0
            videoTitleLabel.alpha = 0.0
            progressTouchArea.alpha = 0.0
            elapsedLabel.alpha = 0.0
            remainingLabel.alpha = 0.0
            UIView.animate(
                withDuration: 0.22,
                delay: 0,
                options: [.curveEaseOut, .beginFromCurrentState],
                animations: {
                    self.portraitVideoContainer.alpha = 1.0
                    self.videoTitleLabel.alpha = 1.0
                    self.progressTouchArea.alpha = 1.0
                    self.elapsedLabel.alpha = 1.0
                    self.remainingLabel.alpha = 1.0
                }
            )
            lastDisplayedTrackId = track.id
            return
        }

        if animateFromCoverFlow && wasCoverFlow && !isVideoTrackActive {
            layoutIfNeeded()
            let exactTargetFrame = artworkView.convert(artworkView.bounds, to: self)

            let flyingCover = UIImageView(frame: sourceCoverFrame)
            flyingCover.image = nextImage
            flyingCover.contentMode = .scaleAspectFill
            flyingCover.clipsToBounds = true
            flyingCover.layer.borderWidth = 0
            addSubview(flyingCover)

            artworkView.alpha = 0.0
            artworkReflectionClipHeightConstraint.constant = nowPlayingReflectionHeight
            artworkReflectionView.alpha = targetReflectionAlpha
            artworkReflectionView.transform = CGAffineTransform(scaleX: 1.0, y: -1.0)
            setNowPlayingReflectionRevealed(false, animated: false)
            trackTitleLabel.alpha = 0.0
            trackIndexLabel.alpha = 0.0
            downloadStatusButton.alpha = 0.0
            trackArtistLabel.alpha = 0.0
            lyricsContainerView.alpha = 0.0
            progressTouchArea.alpha = 0.0
            elapsedLabel.alpha = 0.0
            remainingLabel.alpha = 0.0

            UIView.animate(
                withDuration: 0.30,
                delay: 0,
                options: [.curveEaseOut],
                animations: {
                    flyingCover.frame = exactTargetFrame
                    self.trackTitleLabel.alpha = 1.0
                    self.trackIndexLabel.alpha = isLyricsMode ? 0.0 : 1.0
                    self.downloadStatusButton.alpha = (isLyricsMode || !self.isCurrentTrackStreaming) ? 0.0 : 1.0
                    self.trackArtistLabel.alpha = isLyricsMode ? 0.0 : 1.0
                    self.lyricsContainerView.alpha = isLyricsMode ? 1.0 : 0.0
                    self.progressTouchArea.alpha = 1.0
                    self.elapsedLabel.alpha = 1.0
                    self.remainingLabel.alpha = 1.0
                },
                completion: { _ in
                    self.artworkView.alpha = 1.0
                    flyingCover.removeFromSuperview()
                    self.revealNowPlayingReflectionDownward(transitionToken: transitionToken)
                }
            )
            lastDisplayedTrackId = track.id
            return
        }

        if shouldSlideFromMenu {
            artworkView.layer.transform = CATransform3DIdentity
            artworkView.alpha = 1.0
            artworkReflectionClipView.transform = .identity
            artworkReflectionClipHeightConstraint.constant = nowPlayingReflectionHeight
            artworkReflectionView.transform = CGAffineTransform(scaleX: 1.0, y: -1.0)
            artworkReflectionView.alpha = targetReflectionAlpha
            layoutIfNeeded()
            performMenuSlideTransition(incomingView: nowPlayingContainer, snapshot: outgoingSnapshot, direction: 1)
            lastDisplayedTrackId = track.id
            return
        }

        if isSwitchingTrackInPlace && isVideoTrackActive {
            let dir: CGFloat = transitionDirection > 0 ? 1.0 : -1.0
            suppressNextOutgoingArtworkSnapshot = false
            nowPlayingContainer.layoutIfNeeded()

            portraitVideoContainer.layer.removeAllAnimations()
            videoTitleLabel.layer.removeAllAnimations()
            portraitVideoContainer.transform = CGAffineTransform(translationX: dir * 18.0, y: 0)
            portraitVideoContainer.alpha = 0.25
            videoTitleLabel.transform = CGAffineTransform(translationX: dir * 12.0, y: 0)
            videoTitleLabel.alpha = 0.25
            UIView.animate(
                withDuration: 0.20,
                delay: 0,
                options: [.curveEaseOut, .beginFromCurrentState],
                animations: {
                    self.portraitVideoContainer.transform = .identity
                    self.portraitVideoContainer.alpha = 1.0
                    self.videoTitleLabel.transform = .identity
                    self.videoTitleLabel.alpha = 1.0
                }
            )
            lastDisplayedTrackId = track.id
            return
        }

        if isSwitchingTrackInPlace {
            let dir: CGFloat = transitionDirection > 0 ? 1.0 : -1.0
            let skipOutgoing = suppressNextOutgoingArtworkSnapshot
            suppressNextOutgoingArtworkSnapshot = false
            artworkReflectionClipView.transform = .identity
            artworkReflectionView.image = nextImage
            artworkReflectionView.transform = CGAffineTransform(scaleX: 1.0, y: -1.0)
            artworkReflectionClipHeightConstraint.constant = nowPlayingReflectionHeight
            artworkReflectionView.alpha = targetReflectionAlpha
            setNowPlayingReflectionRevealed(false, animated: false)
            nowPlayingContainer.layoutIfNeeded()
            nowPlayingContainer.insertSubview(cdDiscView, belowSubview: artworkView)
            nowPlayingContainer.bringSubviewToFront(lyricsContainerView)
            nowPlayingContainer.bringSubviewToFront(trackTitleLabel)

            var outgoingCover: UIImageView?
            if !skipOutgoing {
                let oc = UIImageView(frame: artworkView.frame)
                oc.image = previousArtworkImage ?? nextImage
                oc.contentMode = .scaleAspectFill
                oc.clipsToBounds = true
                nowPlayingContainer.insertSubview(oc, aboveSubview: artworkView)
                outgoingCover = oc
            }

            artworkView.layer.transform = CATransform3DIdentity
            artworkView.image = nextImage
            artworkView.alpha = 0.0
            artworkView.transform = skipOutgoing
                ? CGAffineTransform(scaleX: 0.88, y: 0.88)
                : CGAffineTransform(translationX: dir * 24.0, y: 0).scaledBy(x: 0.92, y: 0.92)

            if isLyricsMode {
                if wasPreRetracted {
                    cdDiscCenterXConstraint.constant = 0.0
                    cdDiscView.isHidden = true
                    cdDiscView.alpha = 0.0
                    cdDiscView.resetRotation()
                    cdDiscView.updateArtwork(nextImage)

                    if let oc = outgoingCover {
                        UIView.animate(
                            withDuration: 0.18,
                            delay: 0,
                            options: [.curveEaseIn, .beginFromCurrentState],
                            animations: {
                                oc.transform = CGAffineTransform(translationX: -dir * 22.0, y: 0).scaledBy(x: 0.92, y: 0.92)
                                oc.alpha = 0.0
                            },
                            completion: { _ in
                                oc.removeFromSuperview()
                            }
                        )
                    }

                    UIView.animate(
                        withDuration: 0.28,
                        delay: skipOutgoing ? 0.0 : 0.04,
                        usingSpringWithDamping: 0.88,
                        initialSpringVelocity: 0.25,
                        options: [.curveEaseOut, .beginFromCurrentState],
                        animations: {
                            self.artworkView.transform = .identity
                            self.artworkView.alpha = 1.0
                        },
                        completion: { _ in
                            guard self.trackTransitionToken == transitionToken,
                                  self.barMode == .lyrics,
                                  !self.nowPlayingContainer.isHidden else { return }
                            self.revealNowPlayingReflectionDownward(transitionToken: transitionToken)
                            self.cdDiscCenterXConstraint.constant = 58.0
                            self.cdDiscView.isHidden = false
                            UIView.animate(
                                withDuration: 0.42,
                                delay: 0.02,
                                usingSpringWithDamping: 0.88,
                                initialSpringVelocity: 0.16,
                                options: [.curveEaseOut, .beginFromCurrentState],
                                animations: {
                                    guard self.trackTransitionToken == transitionToken, self.barMode == .lyrics else { return }
                                    self.nowPlayingContainer.layoutIfNeeded()
                                    self.cdDiscView.alpha = 1.0
                                },
                                completion: { _ in
                                    guard self.trackTransitionToken == transitionToken else { return }
                                    self.updateCDDiscSpinState()
                                }
                            )
                        }
                    )
                } else {
                    cdDiscCenterXConstraint.constant = 0.0
                    UIView.animate(
                        withDuration: 0.20,
                        delay: 0,
                        options: [.curveEaseInOut, .beginFromCurrentState],
                        animations: {
                            self.nowPlayingContainer.layoutIfNeeded()
                            self.cdDiscView.alpha = 0.0
                            outgoingCover?.transform = CGAffineTransform(translationX: -dir * 20.0, y: 0).scaledBy(x: 0.92, y: 0.92)
                            outgoingCover?.alpha = 0.0
                        },
                        completion: { _ in
                            outgoingCover?.removeFromSuperview()
                            guard self.trackTransitionToken == transitionToken else { return }
                            self.cdDiscView.resetRotation()
                            self.cdDiscView.updateArtwork(nextImage)
                            guard self.barMode == .lyrics, !self.nowPlayingContainer.isHidden else { return }
                            self.cdDiscCenterXConstraint.constant = 58.0
                            self.cdDiscView.isHidden = false
                            UIView.animate(
                                withDuration: 0.42,
                                delay: 0.04,
                                usingSpringWithDamping: 0.88,
                                initialSpringVelocity: 0.16,
                                options: [.curveEaseOut, .beginFromCurrentState],
                                animations: {
                                    guard self.trackTransitionToken == transitionToken, self.barMode == .lyrics else { return }
                                    self.nowPlayingContainer.layoutIfNeeded()
                                    self.cdDiscView.alpha = 1.0
                                },
                                completion: { _ in
                                    guard self.trackTransitionToken == transitionToken else { return }
                                    self.updateCDDiscSpinState()
                                }
                            )
                        }
                    )

                    UIView.animate(
                        withDuration: 0.28,
                        delay: skipOutgoing ? 0.0 : 0.06,
                        usingSpringWithDamping: 0.88,
                        initialSpringVelocity: 0.25,
                        options: [.curveEaseOut, .beginFromCurrentState],
                        animations: {
                            self.artworkView.transform = .identity
                            self.artworkView.alpha = 1.0
                        },
                        completion: { _ in
                            self.revealNowPlayingReflectionDownward(transitionToken: transitionToken)
                        }
                    )
                }
            } else {
                if let oc = outgoingCover {
                    UIView.animate(
                        withDuration: 0.18,
                        delay: 0,
                        options: [.curveEaseIn, .beginFromCurrentState],
                        animations: {
                            oc.transform = CGAffineTransform(translationX: -dir * 22.0, y: 0).scaledBy(x: 0.92, y: 0.92)
                            oc.alpha = 0.0
                        },
                        completion: { _ in
                            oc.removeFromSuperview()
                        }
                    )
                }

                UIView.animate(
                    withDuration: 0.28,
                    delay: skipOutgoing ? 0.0 : 0.04,
                    usingSpringWithDamping: 0.86,
                    initialSpringVelocity: 0.25,
                    options: [.curveEaseOut, .beginFromCurrentState],
                    animations: {
                        self.artworkView.transform = .identity
                        self.artworkView.alpha = 1.0
                    },
                    completion: { _ in
                        self.revealNowPlayingReflectionDownward(transitionToken: transitionToken)
                    }
                )
            }
        } else {
            suppressNextOutgoingArtworkSnapshot = false
            artworkView.layer.transform = CATransform3DIdentity
            artworkView.transform = .identity
            artworkView.alpha = 1.0
            artworkReflectionView.alpha = targetReflectionAlpha
        }

        lastDisplayedTrackId = track.id
    }

    private func setNowPlayingReflectionRevealed(_ revealed: Bool, animated: Bool) {
        let settled: [NSNumber] = [0.0, 0.22, 0.58, 0.94, 1.0]
        let hidden: [NSNumber] = [0.0, 0.0, 0.0, 0.0, 1.0]
        artworkReflectionMask.removeAnimation(forKey: "revealLocations")
        guard animated && revealed else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            artworkReflectionMask.locations = revealed ? settled : hidden
            CATransaction.commit()
            return
        }
        let anim = CABasicAnimation(keyPath: "locations")
        anim.fromValue = hidden
        anim.toValue = settled
        anim.duration = 0.54
        anim.beginTime = CACurrentMediaTime() + 0.02
        anim.fillMode = .backwards
        anim.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        artworkReflectionMask.locations = settled
        CATransaction.commit()
        artworkReflectionMask.add(anim, forKey: "revealLocations")
    }

    private func revealNowPlayingReflectionDownward(transitionToken: Int) {
        guard trackTransitionToken == transitionToken else { return }
        setNowPlayingReflectionRevealed(true, animated: true)
    }

    private func setBaseHeaderTitle(_ title: String, animated: Bool = false) {
        nonTimerHeaderTitle = title
        guard !isSleepTimerHeaderActive else { return }
        if animated {
            UIView.transition(
                with: headerTitleLabel,
                duration: 0.22,
                options: [.transitionCrossDissolve, .beginFromCurrentState]
            ) {
                self.headerTitleLabel.text = title
            }
        } else {
            headerTitleLabel.text = title
        }
    }

    func setSleepTimerHeaderActive(_ active: Bool, animated: Bool = true) {
        let targetText = active ? "Sleep Time" : nonTimerHeaderTitle
        isSleepTimerHeaderActive = active
        guard headerTitleLabel.text != targetText else { return }
        if animated {
            UIView.transition(
                with: headerTitleLabel,
                duration: 0.22,
                options: [.transitionCrossDissolve, .beginFromCurrentState]
            ) {
                self.headerTitleLabel.text = targetText
            }
        } else {
            headerTitleLabel.text = targetText
        }
    }

    private func headerTitle(for mode: IPodNowPlayingBarMode) -> String {
        if isVideoTrackActive {
            return isVideoAudioOnlyActive ? "Audio Only" : "Videos"
        }
        switch mode {
        case .duration: return "Now Playing"
        case .lyrics:   return "Lyrics"
        }
    }

    func setNowPlayingBarMode(_ mode: IPodNowPlayingBarMode) {
        let wasLyrics = (barMode == .lyrics)
        let isLyrics = (mode == .lyrics)
        barMode = mode
        if !nowPlayingContainer.isHidden {
            setBaseHeaderTitle(headerTitle(for: mode), animated: !isSleepTimerHeaderActive)
        }

        if wasLyrics != isLyrics {
            applyLyricsLayout(active: isLyrics, animated: !nowPlayingContainer.isHidden)
        }

        switch mode {
        case .duration:
            updateProgress(elapsed: lastElapsed, duration: lastDuration)
        case .lyrics:
            updateProgress(elapsed: lastElapsed, duration: lastDuration)
            renderLyricSlots(animatedDirection: 0)
        }
        updateLyricsDisplayLinkState()
    }

    // MARK: - Lyrics Layout & Sync Engine
    private func tightTextRectInNowPlayingContainer(for label: UILabel) -> CGRect {
        let localRect = label.textRect(
            forBounds: CGRect(origin: .zero, size: label.bounds.size),
            limitedToNumberOfLines: label.numberOfLines
        )
        return label.convert(localRect, to: nowPlayingContainer)
    }

    private func applyLyricsLayout(active: Bool, animated: Bool) {
        nowPlayingContainer.insertSubview(cdDiscView, belowSubview: artworkView)
        nowPlayingContainer.bringSubviewToFront(lyricsContainerView)
        nowPlayingContainer.bringSubviewToFront(trackTitleLabel)

        titleTransitionToken &+= 1
        let titleTok = titleTransitionToken
        activeTitleMorphLabel?.layer.removeAllAnimations()
        activeTitleMorphLabel?.removeFromSuperview()
        activeTitleMorphLabel = nil
        trackTitleLabel.layer.removeAllAnimations()
        trackTitleLabel.transform = .identity
        trackTitleLabel.alpha = 1.0

        var startTightRect = CGRect.zero
        let startFont = trackTitleLabel.font ?? UIFont.systemFont(ofSize: active ? 15.5 : 12.5, weight: .bold)
        let startAlignment = trackTitleLabel.textAlignment
        let startAdjustsFit = trackTitleLabel.adjustsFontSizeToFitWidth
        let startMinScale = trackTitleLabel.minimumScaleFactor
        let startShadowOpacity = trackTitleLabel.layer.shadowOpacity
        let startText = trackTitleLabel.text ?? ""

        if animated {
            nowPlayingContainer.layoutIfNeeded()
            startTightRect = tightTextRectInNowPlayingContainer(for: trackTitleLabel)
        }

        let cdPeekOffset: CGFloat = active ? 58.0 : 0.0

        if active {
            NSLayoutConstraint.deactivate(titleNormalConstraints)
            NSLayoutConstraint.activate(titleLyricsConstraints)
            trackTitleLabel.font = UIFont.systemFont(ofSize: 12.5, weight: .bold)
            trackTitleLabel.textAlignment = .center
            trackTitleLabel.adjustsFontSizeToFitWidth = true
            trackTitleLabel.minimumScaleFactor = 0.85
            trackTitleLabel.layer.shadowColor = theme.screenBackground.cgColor
            trackTitleLabel.layer.shadowRadius = 3.0
            trackTitleLabel.layer.shadowOpacity = 0.85
            trackTitleLabel.layer.shadowOffset = .zero
        } else {
            NSLayoutConstraint.deactivate(titleLyricsConstraints)
            NSLayoutConstraint.activate(titleNormalConstraints)
            trackTitleLabel.font = UIFont.systemFont(ofSize: 15.5, weight: .bold)
            trackTitleLabel.textAlignment = .left
            trackTitleLabel.adjustsFontSizeToFitWidth = false
            trackTitleLabel.layer.shadowOpacity = 0.0
        }

        var morphLabel: UILabel?
        var morphTargetCenter = CGPoint.zero
        var morphTargetScale: CGFloat = 1.0

        if animated && !startText.isEmpty && startTightRect.width > 1 && startTightRect.height > 1 {
            // Measure target tight text bounds before setting cdDiscCenterXConstraint so CD slide still animates
            nowPlayingContainer.setNeedsLayout()
            nowPlayingContainer.layoutIfNeeded()
            let endTightRect = tightTextRectInNowPlayingContainer(for: trackTitleLabel)
            if endTightRect.width > 1 && endTightRect.height > 1 {
                let startCenter = CGPoint(x: startTightRect.midX, y: startTightRect.midY)
                let endCenter = CGPoint(x: endTightRect.midX, y: endTightRect.midY)
                let baseFontRatio: CGFloat = active ? (15.5 / 12.5) : (12.5 / 15.5)
                let rawHeightRatio = startTightRect.height / endTightRect.height
                let sBtoA = (abs(rawHeightRatio - baseFontRatio) < 0.18) ? rawHeightRatio : baseFontRatio
                let clampedSBtoA = min(1.45, max(0.68, sBtoA))
                let sAtoB = 1.0 / clampedSBtoA

                let clone = UILabel(frame: CGRect(
                    x: startTightRect.minX - 2.0,
                    y: startTightRect.minY - 1.0,
                    width: ceil(startTightRect.width) + 4.0,
                    height: ceil(startTightRect.height) + 2.0
                ))
                clone.text = startText
                clone.font = startFont
                clone.textColor = trackTitleLabel.textColor
                clone.textAlignment = .center
                clone.numberOfLines = trackTitleLabel.numberOfLines
                clone.lineBreakMode = trackTitleLabel.lineBreakMode
                clone.adjustsFontSizeToFitWidth = startAdjustsFit
                clone.minimumScaleFactor = startMinScale
                clone.layer.shadowColor = theme.screenBackground.cgColor
                clone.layer.shadowRadius = 3.0
                clone.layer.shadowOffset = .zero
                clone.layer.shadowOpacity = startShadowOpacity
                nowPlayingContainer.addSubview(clone)
                activeTitleMorphLabel = clone
                morphLabel = clone
                morphTargetCenter = endCenter
                morphTargetScale = sAtoB

                let endLabelCenter = trackTitleLabel.center
                let endOffset = CGPoint(x: endCenter.x - endLabelCenter.x, y: endCenter.y - endLabelCenter.y)
                let startTx = startCenter.x - (endLabelCenter.x + clampedSBtoA * endOffset.x)
                let startTy = startCenter.y - (endLabelCenter.y + clampedSBtoA * endOffset.y)
                trackTitleLabel.transform = CGAffineTransform(translationX: startTx, y: startTy)
                    .scaledBy(x: clampedSBtoA, y: clampedSBtoA)
                trackTitleLabel.alpha = 0.0
            }
        }

        cdDiscCenterXConstraint.constant = cdPeekOffset

        if animated {
            if active {
                cdDiscView.isHidden = false
                cdDiscView.alpha = 1.0
                updateCDDiscSpinState()
                lyricsContainerView.isHidden = false
                lyricsContainerView.alpha = 0.0
                lyricsContainerView.transform = CGAffineTransform(translationX: 0, y: 10)
                renderLyricSlots(animatedDirection: 0)

                UIView.animate(
                    withDuration: 0.58,
                    delay: 0,
                    usingSpringWithDamping: 0.94,
                    initialSpringVelocity: 0.12,
                    options: [.curveEaseInOut, .beginFromCurrentState],
                    animations: {
                        self.nowPlayingContainer.layoutIfNeeded()
                        self.cdDiscView.alpha = 1.0
                        self.trackArtistLabel.alpha = 0.0
                        self.trackArtistLabel.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
                        self.trackIndexLabel.alpha = 0.0
                        self.downloadStatusButton.alpha = 0.0
                        self.artworkReflectionView.alpha = 0.18
                        self.lyricsContainerView.alpha = 1.0
                        self.lyricsContainerView.transform = .identity
                        self.trackTitleLabel.transform = .identity
                        self.trackTitleLabel.alpha = 1.0
                        if let clone = morphLabel {
                            clone.center = morphTargetCenter
                            clone.transform = CGAffineTransform(scaleX: morphTargetScale, y: morphTargetScale)
                            clone.alpha = 0.0
                        }
                    },
                    completion: { _ in
                        morphLabel?.removeFromSuperview()
                        if self.activeTitleMorphLabel === morphLabel {
                            self.activeTitleMorphLabel = nil
                        }
                        if self.titleTransitionToken == titleTok {
                            self.trackTitleLabel.transform = .identity
                            self.trackTitleLabel.alpha = 1.0
                        }
                        if self.barMode == .lyrics {
                            self.trackArtistLabel.isHidden = true
                            self.trackIndexLabel.isHidden = true
                            self.downloadStatusButton.isHidden = true
                        }
                    }
                )
            } else {
                trackArtistLabel.isHidden = false
                trackIndexLabel.isHidden = false
                downloadStatusButton.isHidden = !isCurrentTrackStreaming
                trackArtistLabel.alpha = 0.0
                trackArtistLabel.transform = CGAffineTransform(translationX: 0, y: 4).scaledBy(x: 0.92, y: 0.92)
                trackIndexLabel.alpha = 0.0
                downloadStatusButton.alpha = 0.0

                UIView.animate(
                    withDuration: 0.58,
                    delay: 0,
                    usingSpringWithDamping: 0.94,
                    initialSpringVelocity: 0.12,
                    options: [.curveEaseInOut, .beginFromCurrentState],
                    animations: {
                        self.nowPlayingContainer.layoutIfNeeded()
                        self.cdDiscView.alpha = 0.0
                        self.artworkReflectionView.alpha = 0.28
                        self.lyricsContainerView.alpha = 0.0
                        self.lyricsContainerView.transform = CGAffineTransform(translationX: 0, y: 8)
                        self.trackTitleLabel.transform = .identity
                        self.trackTitleLabel.alpha = 1.0
                        if let clone = morphLabel {
                            clone.center = morphTargetCenter
                            clone.transform = CGAffineTransform(scaleX: morphTargetScale, y: morphTargetScale)
                            clone.alpha = 0.0
                        }
                    },
                    completion: { _ in
                        morphLabel?.removeFromSuperview()
                        if self.activeTitleMorphLabel === morphLabel {
                            self.activeTitleMorphLabel = nil
                        }
                        if self.titleTransitionToken == titleTok {
                            self.trackTitleLabel.transform = .identity
                            self.trackTitleLabel.alpha = 1.0
                        }
                        if self.barMode != .lyrics {
                            self.cdDiscView.isHidden = true
                            self.updateCDDiscSpinState()
                            self.lyricsContainerView.isHidden = true
                            self.lyricsContainerView.transform = .identity
                        }
                    }
                )

                UIView.animate(
                    withDuration: 0.45,
                    delay: 0.18,
                    options: [.curveEaseOut, .beginFromCurrentState],
                    animations: {
                        self.trackArtistLabel.alpha = 1.0
                        self.trackArtistLabel.transform = .identity
                        self.trackIndexLabel.alpha = 1.0
                        self.downloadStatusButton.alpha = self.isCurrentTrackStreaming ? 1.0 : 0.0
                    }
                )
            }
        } else {
            cdDiscView.isHidden = !active
            cdDiscView.alpha = active ? 1.0 : 0.0
            updateCDDiscSpinState()
            trackArtistLabel.isHidden = active
            trackArtistLabel.alpha = active ? 0.0 : 1.0
            trackArtistLabel.transform = .identity
            trackIndexLabel.isHidden = active
            trackIndexLabel.alpha = active ? 0.0 : 1.0
            downloadStatusButton.isHidden = active || !isCurrentTrackStreaming
            downloadStatusButton.alpha = (active || !isCurrentTrackStreaming) ? 0.0 : 1.0
            artworkReflectionView.alpha = active ? 0.18 : 0.28
            lyricsContainerView.isHidden = !active
            lyricsContainerView.alpha = active ? 1.0 : 0.0
            lyricsContainerView.transform = .identity
            if active {
                renderLyricSlots(animatedDirection: 0)
            }
            nowPlayingContainer.layoutIfNeeded()
        }
    }

    func setLyricsLoading(for trackId: String) {
        currentLyrics = nil
        lyricDisplayItems.removeAll()
        cachedDisplayHeights.removeAll()
        lyricsLoadingTrackId = trackId
        lyricsUnavailableTrackId = nil
        activeDisplayIndex = nil
        displayLyricCenterIndex = 0
        visualLyricPos = 0
        targetLyricPos = 0
        lyricAnimDuration = 0
        isLyricsAutoScroll = true
        updateLyricsDisplayLinkState()
        renderLyricSlots(animatedDirection: 0)
    }

    func applyLyrics(_ lyrics: IPodTrackLyrics?, for trackId: String, currentElapsed: TimeInterval) {
        if lyricsLoadingTrackId == trackId {
            lyricsLoadingTrackId = nil
        }
        clearLyricPoolLabels(animated: false)
        lastLyricsSyncElapsed = currentElapsed
        lastLyricsSyncTimestamp = CACurrentMediaTime()

        guard let lyrics = lyrics, !lyrics.lines.isEmpty else {
            currentLyrics = nil
            lyricDisplayItems.removeAll()
            cachedDisplayHeights.removeAll()
            lyricsUnavailableTrackId = trackId
            activeDisplayIndex = nil
            displayLyricCenterIndex = 0
            visualLyricPos = 0
            targetLyricPos = 0
            lyricAnimDuration = 0
            isLyricsAutoScroll = true
            updateLyricsDisplayLinkState()
            renderLyricSlots(animatedDirection: 0)
            return
        }

        lyricsUnavailableTrackId = nil
        currentLyrics = lyrics
        rebuildLyricDisplayItems()
        isLyricsAutoScroll = true
        activeDisplayIndex = computeActiveDisplayIndex(for: currentElapsed)
        displayLyricCenterIndex = activeDisplayIndex ?? 0
        visualLyricPos = CGFloat(displayLyricCenterIndex)
        targetLyricPos = visualLyricPos
        lyricAnimDuration = 0
        updateLyricsDisplayLinkState()
        renderLyricSlots(animatedDirection: 0)
    }

    func scrollLyrics(by steps: Int) {
        guard !lyricDisplayItems.isEmpty else { return }
        let oldCenter = displayLyricCenterIndex
        let newCenter = min(max(0, oldCenter + steps), lyricDisplayItems.count - 1)
        guard newCenter != oldCenter else { return }

        displayLyricCenterIndex = newCenter
        if currentLyrics?.isSynced == true {
            isLyricsAutoScroll = (activeDisplayIndex != nil && newCenter == activeDisplayIndex!)
        } else {
            isLyricsAutoScroll = false
        }

        isManualFastScrolling = true
        lyricAnimStartPos = visualLyricPos
        targetLyricPos = CGFloat(newCenter)
        lyricAnimStartTime = CACurrentMediaTime()
        lyricAnimDuration = 0.16
        updateLyricsDisplayLinkState()
        layoutLyricItemsFrame(at: visualLyricPos, smoothElapsed: currentSmoothLyricsElapsed())
    }

    @discardableResult
    func returnToActiveLyricsIfNeeded() -> Bool {
        guard barMode == .lyrics,
              !nowPlayingContainer.isHidden,
              let lyrics = currentLyrics,
              lyrics.isSynced,
              !lyricDisplayItems.isEmpty else { return false }

        let smoothElapsed = currentSmoothLyricsElapsed()
        let targetIndex = min(max(0, activeDisplayIndex ?? computeActiveDisplayIndex(for: smoothElapsed) ?? 0), lyricDisplayItems.count - 1)
        let targetPos = CGFloat(targetIndex)
        let dist = abs(targetPos - visualLyricPos)
        guard !isLyricsAutoScroll || displayLyricCenterIndex != targetIndex || dist > 0.05 else { return false }

        isLyricsAutoScroll = true
        isManualFastScrolling = false
        displayLyricCenterIndex = targetIndex
        lyricAnimStartPos = visualLyricPos
        targetLyricPos = targetPos
        lyricAnimStartTime = CACurrentMediaTime()
        // Travel smoothly across however many lines the user scrolled forward/backward
        lyricAnimDuration = min(1.30, max(0.46, 0.40 + Double(dist) * 0.036))
        updateLyricsDisplayLinkState()
        layoutLyricItemsFrame(at: visualLyricPos, smoothElapsed: smoothElapsed)
        return true
    }

    private func isAnimatingLyricPosition() -> Bool {
        return lyricAnimDuration > 0 && abs(targetLyricPos - visualLyricPos) > 0.0005
    }

    private func updateLyricsDisplayLinkState() {
        let canDisplayLyrics = (barMode == .lyrics) && !nowPlayingContainer.isHidden
        let needsSyncTick = isPlaybackRunningForLyrics && (currentLyrics?.isSynced == true) && !lyricDisplayItems.isEmpty
        let needsScrollTick = !lyricDisplayItems.isEmpty && isAnimatingLyricPosition()
        let shouldRun = canDisplayLyrics && (needsSyncTick || needsScrollTick)

        if shouldRun {
            if lyricsDisplayLink == nil {
                let link = CADisplayLink(target: self, selector: #selector(stepLyricsDisplayLink))
                link.preferredFramesPerSecond = 60
                link.add(to: .main, forMode: .common)
                lyricsDisplayLink = link
            }
        } else {
            lyricsDisplayLink?.invalidate()
            lyricsDisplayLink = nil
        }
    }

    @objc private func stepLyricsDisplayLink() {
        guard barMode == .lyrics, !nowPlayingContainer.isHidden else {
            updateLyricsDisplayLinkState()
            return
        }

        let now = CACurrentMediaTime()
        let smoothElapsed = currentSmoothLyricsElapsed()
        if isPlaybackRunningForLyrics && currentLyrics?.isSynced == true {
            updateLyricsPlaybackTime(smoothElapsed)
        }

        if lyricAnimDuration > 0 && abs(targetLyricPos - visualLyricPos) > 0.0005 {
            let rawT = min(max((now - lyricAnimStartTime) / lyricAnimDuration, 0.0), 1.0)
            let eased: Double
            if isManualFastScrolling {
                eased = 1.0 - pow(1.0 - rawT, 2.2)
            } else {
                eased = rawT < 0.5
                    ? 4.0 * rawT * rawT * rawT
                    : 1.0 - pow(-2.0 * rawT + 2.0, 3.0) / 2.0
            }
            visualLyricPos = lyricAnimStartPos + (targetLyricPos - lyricAnimStartPos) * CGFloat(eased)
            if rawT >= 1.0 {
                visualLyricPos = targetLyricPos
                lyricAnimDuration = 0
                isManualFastScrolling = false
            }
        } else {
            visualLyricPos = targetLyricPos
            lyricAnimDuration = 0
            isManualFastScrolling = false
        }

        layoutLyricItemsFrame(at: visualLyricPos, smoothElapsed: smoothElapsed)

        if !isAnimatingLyricPosition() && !(isPlaybackRunningForLyrics && currentLyrics?.isSynced == true) {
            updateLyricsDisplayLinkState()
        }
    }

    private func currentSmoothLyricsElapsed() -> TimeInterval {
        if isPlaybackRunningForLyrics {
            return lastLyricsSyncElapsed + (CACurrentMediaTime() - lastLyricsSyncTimestamp)
        }
        return lastLyricsSyncElapsed
    }

    private func isInstrumentalLineText(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.isEmpty { return true }
        let markers: Set<String> = [
            "♪", "♫", "🎵", "🎶", "...", "..", "~", "—", "-", "•", "•••",
            "instrumental", "(instrumental)", "[instrumental]", "music", "(music)", "[music]"
        ]
        return markers.contains(trimmed)
    }

    private func estimatedVocalWindow(for text: String) -> TimeInterval {
        let words = Double(max(1, text.split(separator: " ").count))
        let chars = Double(text.count)
        return min(11.0, max(5.5, words * 0.65 + chars * 0.08 + 2.2))
    }

    private func rebuildLyricDisplayItems() {
        lyricDisplayItems.removeAll()
        cachedDisplayHeights.removeAll()
        guard let lyrics = currentLyrics, !lyrics.lines.isEmpty else { return }

        if !lyrics.isSynced {
            for (i, line) in lyrics.lines.enumerated() {
                lyricDisplayItems.append(.line(lineIndex: i, text: line.text, startTime: nil))
            }
            return
        }

        if let firstT = lyrics.lines.first?.time, firstT >= 3.0 {
            lyricDisplayItems.append(.instrumental(
                startTime: 0.0,
                endTime: max(0.5, firstT - 0.15),
                isIntro: true
            ))
        }

        for (i, line) in lyrics.lines.enumerated() {
            let start = line.time ?? 0
            let nextT = lyrics.lines.indices.contains(i + 1) ? (lyrics.lines[i + 1].time ?? max(start + 1.0, lastDuration)) : max(start + 1.0, lastDuration)
            if isInstrumentalLineText(line.text) && (nextT - 0.15 - start) >= 4.0 {
                lyricDisplayItems.append(.instrumental(
                    startTime: start,
                    endTime: max(start + 0.5, nextT - 0.15),
                    isIntro: false
                ))
                continue
            }

            lyricDisplayItems.append(.line(lineIndex: i, text: line.text, startTime: line.time))

            // Embed mid-song instrumental loader inline so it glides into view instead of popping in abruptly
            if lyrics.lines.indices.contains(i + 1),
               let lineStart = line.time,
               let upcomingT = lyrics.lines[i + 1].time,
               upcomingT - lineStart >= 18.0 {
                let estimatedSing = estimatedVocalWindow(for: line.text)
                let gapStart = lineStart + estimatedSing + 1.2
                let gapEnd = upcomingT - 0.15
                if gapEnd - gapStart >= 6.0 {
                    lyricDisplayItems.append(.instrumental(
                        startTime: gapStart,
                        endTime: gapEnd,
                        isIntro: false
                    ))
                }
            }
        }
    }

    private func computeActiveDisplayIndex(for elapsed: TimeInterval) -> Int? {
        guard let lyrics = currentLyrics, lyrics.isSynced, !lyricDisplayItems.isEmpty else { return nil }
        let leadTarget = elapsed + 0.15
        var matched: Int?
        for (idx, item) in lyricDisplayItems.enumerated() {
            switch item {
            case .line(_, _, let start?):
                if start <= leadTarget {
                    matched = idx
                } else {
                    return matched
                }
            case .line(_, _, nil):
                break
            case .instrumental(let s, let e, let isIntro):
                if isIntro {
                    if elapsed < e {
                        return idx
                    }
                    matched = idx
                } else {
                    if elapsed >= s && elapsed < e {
                        return idx
                    } else if s > elapsed {
                        return matched
                    }
                    matched = idx
                }
            }
        }
        return matched
    }

    private func updateLyricsPlaybackTime(_ elapsed: TimeInterval) {
        guard let lyrics = currentLyrics, lyrics.isSynced, !lyricDisplayItems.isEmpty else { return }
        let newActive = computeActiveDisplayIndex(for: elapsed)
        guard newActive != activeDisplayIndex else { return }

        activeDisplayIndex = newActive

        if !isLyricsAutoScroll {
            if let act = newActive, act == displayLyricCenterIndex {
                isLyricsAutoScroll = true
            }
            return
        }

        if let act = newActive, act != displayLyricCenterIndex {
            displayLyricCenterIndex = act
            isManualFastScrolling = false
            if barMode == .lyrics && !nowPlayingContainer.isHidden {
                lyricAnimStartPos = visualLyricPos
                targetLyricPos = CGFloat(act)
                lyricAnimStartTime = CACurrentMediaTime()
                lyricAnimDuration = 0.56
                updateLyricsDisplayLinkState()
            } else {
                visualLyricPos = CGFloat(act)
                targetLyricPos = visualLyricPos
                lyricAnimDuration = 0
            }
        }
    }

    private func karaokeProgress(forDisplayIndex displayIndex: Int, elapsed: TimeInterval) -> Double {
        guard let lyrics = currentLyrics, lyrics.isSynced,
              lyricDisplayItems.indices.contains(displayIndex),
              case .line(let origIdx, let lineText, let start?) = lyricDisplayItems[displayIndex] else {
            return 1.0
        }

        let words = Double(max(1, lineText.split(separator: " ").count))
        let chars = Double(lineText.count)
        let slowVocalCap = max(4.2, words * 0.54 + chars * 0.045 + 1.10)

        let singingWindow: TimeInterval
        if lyrics.lines.indices.contains(origIdx + 1), let nextT = lyrics.lines[origIdx + 1].time {
            let gap = max(0.45, nextT - start)
            if gap >= 18.0 {
                // Mid-song break follows: finish singing highlight ahead of the inline loader
                singingWindow = min(9.0, slowVocalCap)
            } else if gap <= 4.5 {
                singingWindow = max(0.42, gap * 0.84)
            } else {
                // Keep slow lines responsive without stretching across trailing silence/breaths
                let slowBudget = min(9.0, slowVocalCap + min(1.4, (gap - 4.5) * 0.20))
                singingWindow = min(gap * 0.80, slowBudget)
            }
        } else {
            let remaining = max(1.0, lastDuration - start)
            let slowBudget = min(9.0, slowVocalCap + min(1.4, max(0.0, remaining - 4.5) * 0.20))
            singingWindow = min(remaining * 0.82, slowBudget)
        }
        let linear = min(max((elapsed + 0.12 - start) / max(0.4, singingWindow), 0.0), 1.0)
        return pow(linear, 0.91)
    }

    private func interpolateColor(from c1: UIColor, to c2: UIColor, t: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 1
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 1
        if !c1.getRed(&r1, green: &g1, blue: &b1, alpha: &a1) {
            var w: CGFloat = 0
            c1.getWhite(&w, alpha: &a1)
            r1 = w; g1 = w; b1 = w
        }
        if !c2.getRed(&r2, green: &g2, blue: &b2, alpha: &a2) {
            var w: CGFloat = 0
            c2.getWhite(&w, alpha: &a2)
            r2 = w; g2 = w; b2 = w
        }
        let clamped = min(max(t, 0.0), 1.0)
        return UIColor(
            red: r1 + (r2 - r1) * clamped,
            green: g1 + (g2 - g1) * clamped,
            blue: b1 + (b2 - b1) * clamped,
            alpha: a1 + (a2 - a1) * clamped
        )
    }

    private func lyricBaseFont() -> UIFont {
        return UIFont.systemFont(ofSize: 13.0, weight: .bold)
    }

    private func lyricParagraphStyle(for font: UIFont) -> NSParagraphStyle {
        let fixedLineHeight = ceil(font.lineHeight + 3.5)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.minimumLineHeight = fixedLineHeight
        paragraph.maximumLineHeight = fixedLineHeight
        paragraph.lineSpacing = 0
        return paragraph
    }

    private func measureLyricLabelHeight(text: String, width: CGFloat) -> CGFloat {
        let font = lyricBaseFont()
        let paragraph = lyricParagraphStyle(for: font)
        let rect = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [
                .font: font,
                .paragraphStyle: paragraph
            ],
            context: nil
        )
        return max(ceil(font.lineHeight + 3.5), ceil(rect.height))
    }

    private func buildStaticLyricAttributedText(text: String, color: UIColor) -> NSAttributedString {
        let font = lyricBaseFont()
        let paragraph = lyricParagraphStyle(for: font)
        return NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: paragraph
            ]
        )
    }

    private func buildKaraokeAttributedText(
        text: String,
        litColor: UIColor,
        dimmedColor: UIColor,
        progress: Double
    ) -> NSAttributedString {
        let font = lyricBaseFont()
        let paragraph = lyricParagraphStyle(for: font)

        let attr = NSMutableAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: dimmedColor,
                .paragraphStyle: paragraph
            ]
        )

        let nsStr = text as NSString
        var ranges: [NSRange] = []
        var pos = 0
        while pos < nsStr.length {
            let r = nsStr.rangeOfComposedCharacterSequence(at: pos)
            ranges.append(r)
            pos = r.location + r.length
        }
        guard !ranges.isEmpty else { return attr }

        let clampedProg = min(max(progress, 0.0), 1.0)

        // Compute vocal-weighted character timeline so vowels/syllables pace naturally instead of rushing early words
        let vowels = Set<Character>(["a", "e", "i", "o", "u", "y"])
        var cumWeights: [Double] = []
        cumWeights.reserveCapacity(ranges.count)
        var running = 0.0
        for r in ranges {
            let token = nsStr.substring(with: r).lowercased()
            let ch = token.first ?? " "
            let w: Double
            if ch.isWhitespace {
                w = 0.25
            } else if ch == "," || ch == ";" || ch == "—" || ch == "…" {
                w = 1.25
            } else if vowels.contains(ch) {
                w = 1.28
            } else if ch.isLetter {
                w = 0.85
            } else {
                w = 0.45
            }
            running += w
            cumWeights.append(running)
        }

        let targetWeight = (-0.15 + (Double(ranges.count) + 1.15) * clampedProg) * (running / Double(ranges.count))
        var cursor = -0.15 + (Double(ranges.count) + 1.15) * clampedProg
        if running > 0 {
            var mappedIdx = Double(ranges.count)
            for (idx, cw) in cumWeights.enumerated() {
                let prev = idx > 0 ? cumWeights[idx - 1] : 0.0
                if targetWeight <= cw {
                    let frac = (cw > prev) ? (targetWeight - prev) / (cw - prev) : 0.0
                    mappedIdx = Double(idx) + frac
                    break
                }
            }
            if targetWeight < 0 {
                mappedIdx = targetWeight / max(0.25, cumWeights.first ?? 1.0)
            } else if targetWeight > running {
                mappedIdx = Double(ranges.count) + (targetWeight - running) / max(0.25, (running / Double(ranges.count)))
            }
            cursor = mappedIdx
        }

        for (i, range) in ranges.enumerated() {
            let rawT = (cursor - Double(i)) / 2.2 + 0.5
            let t = CGFloat(min(max(rawT, 0.0), 1.0))
            let color = interpolateColor(from: dimmedColor, to: litColor, t: t)
            attr.addAttribute(.foregroundColor, value: color, range: range)

            // Smooth cosine micro-wave only around the active cursor; passed words settle at baseline 0
            if clampedProg > 0.01 && clampedProg < 0.985 {
                let dist = abs(cursor - Double(i))
                if dist < 3.0 {
                    let lift = CGFloat(0.5 * (1.0 + cos(Double.pi * dist / 3.0)) * 1.15)
                    attr.addAttribute(.baselineOffset, value: lift, range: range)
                }
            }
        }
        return attr
    }

    private func makePoolLyricLabel() -> UILabel {
        let label = UILabel()
        label.numberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.textAlignment = .center
        label.font = lyricBaseFont()
        label.layer.contentsScale = UIScreen.main.scale
        return label
    }

    private func clearLyricPoolLabels(animated: Bool) {
        let existing = lyricLabelsByIndex
        lyricLabelsByIndex.removeAll()
        lyricStyledActiveByIndex.removeAll()
        for (_, label) in existing {
            if animated {
                UIView.animate(withDuration: 0.2, animations: {
                    label.alpha = 0.0
                }, completion: { _ in
                    label.removeFromSuperview()
                })
            } else {
                label.removeFromSuperview()
            }
        }
    }

    private func ensureCachedDisplayHeights(for contentW: CGFloat) {
        if abs(cachedMeasureWidth - contentW) > 0.5 || cachedDisplayHeights.count != lyricDisplayItems.count {
            cachedMeasureWidth = contentW
            cachedDisplayHeights = lyricDisplayItems.map { item in
                switch item {
                case .line(_, let text, _):
                    return measureLyricLabelHeight(text: text, width: contentW)
                case .instrumental:
                    return 34.0
                }
            }
        }
    }

    private func anchorYPositions(forAnchor anchorIdx: Int, minIdx: Int, maxIdx: Int, containerH: CGFloat) -> [Int: CGFloat] {
        var result: [Int: CGFloat] = [:]
        guard lyricDisplayItems.indices.contains(anchorIdx) else { return result }
        let slotGap: CGFloat = 10.0

        func anchorScale(offset d: Int) -> CGFloat {
            let ad = abs(d)
            if ad == 0 { return 1.0 }
            if ad == 1 { return 0.76 }
            return 0.62
        }

        func itemHeight(_ i: Int) -> CGFloat {
            return cachedDisplayHeights.indices.contains(i) ? cachedDisplayHeights[i] : 22.0
        }

        result[anchorIdx] = containerH / 2.0

        if anchorIdx - 1 >= minIdx {
            for k in stride(from: anchorIdx - 1, through: minIdx, by: -1) {
                let below = k + 1
                let belowY = result[below] ?? (containerH / 2.0)
                let belowH = itemHeight(below) * anchorScale(offset: below - anchorIdx)
                let curH = itemHeight(k) * anchorScale(offset: k - anchorIdx)
                result[k] = belowY - belowH / 2.0 - slotGap - curH / 2.0
            }
        }

        if anchorIdx + 1 <= maxIdx {
            for k in (anchorIdx + 1)...maxIdx {
                let above = k - 1
                let aboveY = result[above] ?? (containerH / 2.0)
                let aboveH = itemHeight(above) * anchorScale(offset: above - anchorIdx)
                let curH = itemHeight(k) * anchorScale(offset: k - anchorIdx)
                result[k] = aboveY + aboveH / 2.0 + slotGap + curH / 2.0
            }
        }

        return result
    }

    private func renderLyricSlots(animatedDirection: Int) {
        let smoothElapsed = currentSmoothLyricsElapsed()
        guard !lyricDisplayItems.isEmpty else {
            layoutLyricItemsFrame(at: 0, smoothElapsed: smoothElapsed)
            return
        }

        if animatedDirection != 0 && barMode == .lyrics && !nowPlayingContainer.isHidden {
            lyricAnimStartPos = visualLyricPos
            targetLyricPos = CGFloat(min(max(0, displayLyricCenterIndex), lyricDisplayItems.count - 1))
            lyricAnimStartTime = CACurrentMediaTime()
            if !isManualFastScrolling && lyricAnimDuration <= 0 {
                lyricAnimDuration = 0.56
            }
            updateLyricsDisplayLinkState()
        } else {
            visualLyricPos = CGFloat(min(max(0, displayLyricCenterIndex), lyricDisplayItems.count - 1))
            targetLyricPos = visualLyricPos
            lyricAnimDuration = 0
            isManualFastScrolling = false
        }

        layoutLyricItemsFrame(at: visualLyricPos, smoothElapsed: smoothElapsed)
    }

    private func layoutLyricItemsFrame(at pos: CGFloat, smoothElapsed: TimeInterval) {
        guard !lyricDisplayItems.isEmpty else {
            clearLyricPoolLabels(animated: false)
            instrumentalSpinnerView.isHidden = true
            instrumentalSpinnerView.setProgress(0.0)
            instrumentalSpinnerView.transform = .identity
            instrumentalSpinnerView.alpha = 1.0

            lyricStatusLabel.isHidden = false
            lyricStatusLabel.font = UIFont.systemFont(ofSize: 12.0, weight: .semibold)
            lyricStatusLabel.textColor = theme.secondaryText.withAlphaComponent(0.75)
            lyricStatusLabel.text = lyricsLoadingTrackId != nil ? "Searching lyrics..." : "Lyrics unavailable"
            return
        }

        lyricStatusLabel.isHidden = true
        let containerW = lyricsContainerView.bounds.width
        let containerH = lyricsContainerView.bounds.height
        guard containerW > 20 && containerH > 20 else { return }

        let contentW = max(60.0, containerW - 4.0)
        let centerX = containerW / 2.0
        ensureCachedDisplayHeights(for: contentW)

        let count = lyricDisplayItems.count
        let clampedPos = min(max(pos, 0.0), CGFloat(count - 1))
        let p0 = min(max(0, Int(floor(clampedPos))), count - 1)
        let p1 = min(count - 1, p0 + 1)
        let frac = clampedPos - CGFloat(p0)

        let minVis = max(0, p0 - 3)
        let maxVis = min(count - 1, p1 + 3)

        let yMap0 = anchorYPositions(forAnchor: p0, minIdx: minVis, maxIdx: maxVis, containerH: containerH)
        let yMap1 = (p1 == p0) ? yMap0 : anchorYPositions(forAnchor: p1, minIdx: minVis, maxIdx: maxVis, containerH: containerH)

        let existingKeys = Array(lyricLabelsByIndex.keys)
        for idx in existingKeys where idx < minVis || idx > maxVis {
            lyricLabelsByIndex.removeValue(forKey: idx)?.removeFromSuperview()
            lyricStyledActiveByIndex.removeValue(forKey: idx)
        }

        let isSynced = (currentLyrics?.isSynced == true)
        let litColor = theme.activeDeepAccentColor
        let dimmedColor = (theme == .obsidian ? UIColor.white : theme.primaryText).withAlphaComponent(0.36)
        let glowColor = theme.activeAccentColor.cgColor
        let baseGlow: Float = theme == .obsidian ? 0.80 : 0.48
        let staticColor = isSynced
            ? theme.secondaryText.withAlphaComponent(0.76)
            : theme.primaryText.withAlphaComponent(0.88)

        var chosenSpinnerState: (dist: CGFloat, y: CGFloat, scale: CGFloat, alpha: CGFloat, progress: CGFloat)?

        for idx in minVis...maxVis {
            let y0 = yMap0[idx] ?? (containerH / 2.0)
            let y1 = yMap1[idx] ?? (containerH / 2.0)
            let y = (1.0 - frac) * y0 + frac * y1
            let dist = abs(CGFloat(idx) - clampedPos)
            let scale: CGFloat = dist <= 1.0 ? (1.0 - (1.0 - 0.76) * dist) : max(0.62, 0.76 - 0.14 * (dist - 1.0))

            let baseAlpha: CGFloat
            if dist <= 1.0 {
                baseAlpha = 1.0 - (1.0 - 0.72) * dist
            } else if dist < 2.2 {
                baseAlpha = max(0.0, 0.72 * (1.0 - (dist - 1.0) / 1.2))
            } else {
                baseAlpha = 0.0
            }

            switch lyricDisplayItems[idx] {
            case .instrumental(let startTime, let endTime, _):
                lyricLabelsByIndex.removeValue(forKey: idx)?.removeFromSuperview()
                lyricStyledActiveByIndex.removeValue(forKey: idx)

                let prog: Double
                if smoothElapsed >= endTime {
                    prog = 1.0
                } else if smoothElapsed <= startTime {
                    prog = 0.0
                } else {
                    prog = min(max((smoothElapsed - startTime) / max(0.5, endTime - startTime), 0.0), 1.0)
                }

                // Keep inline loader visible in bottom (upcoming), center (active), and top (completed) slots
                let instAlpha: CGFloat = (activeDisplayIndex == idx) ? baseAlpha : (baseAlpha * 0.78)

                if instAlpha > 0.01 {
                    if chosenSpinnerState == nil || dist < chosenSpinnerState!.dist {
                        chosenSpinnerState = (dist, y, scale, instAlpha, CGFloat(prog))
                    }
                }

            case .line(_, let text, _):
                let label: UILabel
                if let existing = lyricLabelsByIndex[idx] {
                    label = existing
                } else {
                    let created = makePoolLyricLabel()
                    lyricsSlotsContainer.addSubview(created)
                    lyricLabelsByIndex[idx] = created
                    label = created
                }

                let h = cachedDisplayHeights.indices.contains(idx) ? cachedDisplayHeights[idx] : 22.0
                let targetSize = CGSize(width: contentW, height: h)
                if label.bounds.size != targetSize {
                    label.bounds = CGRect(origin: .zero, size: targetSize)
                }

                let isSongActiveLine = isSynced && (activeDisplayIndex == idx)
                if isSongActiveLine {
                    let prog = karaokeProgress(forDisplayIndex: idx, elapsed: smoothElapsed)
                    label.attributedText = buildKaraokeAttributedText(
                        text: text,
                        litColor: litColor,
                        dimmedColor: dimmedColor,
                        progress: prog
                    )
                    label.layer.shadowColor = glowColor
                    label.layer.shadowRadius = dist < 0.5 ? 6.0 : 5.0
                    label.layer.shadowOffset = .zero
                    label.layer.shadowOpacity = baseGlow * max(0.0, 1.0 - Float(dist) * 0.85)
                    lyricStyledActiveByIndex[idx] = true
                } else {
                    if lyricStyledActiveByIndex[idx] != false {
                        label.attributedText = buildStaticLyricAttributedText(text: text, color: staticColor)
                        label.layer.shadowOpacity = 0.0
                        lyricStyledActiveByIndex[idx] = false
                    }
                }

                label.center = CGPoint(x: centerX, y: y)
                label.transform = CGAffineTransform(scaleX: scale, y: scale)
                label.alpha = baseAlpha
            }
        }

        if let spinner = chosenSpinnerState {
            instrumentalSpinnerView.setColor(theme.activeDeepAccentColor)
            instrumentalSpinnerView.setProgress(spinner.progress)
            instrumentalSpinnerView.center = CGPoint(x: centerX, y: spinner.y)
            instrumentalSpinnerView.transform = CGAffineTransform(scaleX: spinner.scale, y: spinner.scale)
            instrumentalSpinnerView.alpha = spinner.alpha
            instrumentalSpinnerView.isHidden = false
        } else {
            instrumentalSpinnerView.isHidden = true
            instrumentalSpinnerView.setProgress(0.0)
            instrumentalSpinnerView.transform = .identity
            instrumentalSpinnerView.alpha = 1.0
        }
    }

    func updateNowPlayingDownloadState(_ state: IPodTrackDownloadState?, isStreamingTrack: Bool) {
        isCurrentTrackStreaming = isStreamingTrack
        if !isStreamingTrack {
            downloadStatusButton.isHidden = true
            downloadStatusButton.alpha = 0.0
            return
        }
        downloadStatusButton.applyTheme(theme)
        downloadStatusButton.setState(state ?? .notDownloaded)
        let shouldHide = (barMode == .lyrics)
        downloadStatusButton.isHidden = shouldHide
        downloadStatusButton.alpha = shouldHide ? 0.0 : 1.0
    }

    func setNowPlayingArtworkPressed(_ pressed: Bool, animated: Bool) {
        let targetArtworkTransform = pressed ? CGAffineTransform(scaleX: 0.88, y: 0.88) : .identity
        guard animated else {
            artworkView.transform = targetArtworkTransform
            artworkReflectionClipView.transform = targetArtworkTransform
            return
        }
        if pressed {
            UIView.animate(
                withDuration: 0.18,
                delay: 0,
                options: [.curveEaseOut, .beginFromCurrentState]
            ) {
                self.artworkView.transform = targetArtworkTransform
                self.artworkReflectionClipView.transform = targetArtworkTransform
            }
        } else {
            UIView.animate(
                withDuration: 0.30,
                delay: 0,
                usingSpringWithDamping: 0.72,
                initialSpringVelocity: 0.45,
                options: [.curveEaseOut, .beginFromCurrentState]
            ) {
                self.artworkView.transform = targetArtworkTransform
                self.artworkReflectionClipView.transform = targetArtworkTransform
            }
        }
    }

    func setCenteredCoverFlowArtworkPressed(_ pressed: Bool, animated: Bool) {
        guard isCoverFlowActive,
              let cell = coverCollectionView.cellForItem(at: IndexPath(item: selectedIndex, section: 0)) as? IPodCoverFlowCell else {
            return
        }
        let targetCoverTransform = pressed ? CGAffineTransform(scaleX: 0.88, y: 0.88) : .identity
        guard animated else {
            cell.coverImageView.transform = targetCoverTransform
            cell.reflectionClipView.transform = targetCoverTransform
            return
        }
        if pressed {
            UIView.animate(
                withDuration: 0.18,
                delay: 0,
                options: [.curveEaseOut, .beginFromCurrentState]
            ) {
                cell.coverImageView.transform = targetCoverTransform
                cell.reflectionClipView.transform = targetCoverTransform
            }
        } else {
            UIView.animate(
                withDuration: 0.30,
                delay: 0,
                usingSpringWithDamping: 0.72,
                initialSpringVelocity: 0.45,
                options: [.curveEaseOut, .beginFromCurrentState]
            ) {
                cell.coverImageView.transform = targetCoverTransform
                cell.reflectionClipView.transform = targetCoverTransform
            }
        }
    }

    func shatterNowPlayingArtwork(keepHiddenForTrackChange: Bool = false, completion: @escaping () -> Void) {
        layoutIfNeeded()
        let frameInScreen = artworkView.convert(artworkView.bounds, to: self)
        let img = artworkView.image ?? makeDefaultNoteArtwork()
        performShatterAnimation(
            image: img,
            frameInScreen: frameInScreen,
            onHideSource: {
                self.artworkView.alpha = 0.0
                self.artworkReflectionView.alpha = 0.0
            },
            onCleanupSource: {
                self.artworkView.transform = .identity
                self.artworkReflectionClipView.transform = .identity
                self.artworkReflectionClipHeightConstraint.constant = self.nowPlayingReflectionHeight
                self.artworkReflectionView.transform = CGAffineTransform(scaleX: 1.0, y: -1.0)
                if keepHiddenForTrackChange {
                    self.suppressNextOutgoingArtworkSnapshot = true
                } else {
                    self.artworkView.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
                    UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut]) {
                        self.artworkView.transform = .identity
                        self.artworkView.alpha = 1.0
                        self.artworkReflectionView.alpha = (self.barMode == .lyrics) ? 0.18 : 0.28
                    }
                }
            },
            completion: completion
        )
    }

    func shatterCenteredCoverFlowArtwork(completion: @escaping () -> Void) {
        layoutIfNeeded()
        guard isCoverFlowActive,
              let cell = coverCollectionView.cellForItem(at: IndexPath(item: selectedIndex, section: 0)) as? IPodCoverFlowCell else {
            completion()
            return
        }
        let frameInScreen = cell.coverImageView.convert(cell.coverImageView.bounds, to: self)
        let img = cell.coverImageView.image ?? makeDefaultNoteArtwork()
        performShatterAnimation(
            image: img,
            frameInScreen: frameInScreen,
            onHideSource: {
                cell.coverImageView.alpha = 0.0
                cell.reflectionImageView.alpha = 0.0
            },
            onCleanupSource: {
                cell.coverImageView.transform = .identity
                cell.reflectionClipView.transform = .identity
                cell.reflectionClipHeightConstraint.constant = 76.0
                cell.reflectionImageView.transform = CGAffineTransform(scaleX: 1.0, y: -1.0)
            },
            completion: completion
        )
    }

    private func performShatterAnimation(
        image: UIImage?,
        frameInScreen: CGRect,
        onHideSource: () -> Void,
        onCleanupSource: @escaping () -> Void,
        completion: @escaping () -> Void
    ) {
        guard frameInScreen.width > 8, frameInScreen.height > 8 else {
            completion()
            return
        }

        let gridRows = 5
        let gridCols = 5
        let rendererFormat = UIGraphicsImageRendererFormat()
        rendererFormat.scale = UIScreen.main.scale
        rendererFormat.opaque = false
        let squareImg = UIGraphicsImageRenderer(size: frameInScreen.size, format: rendererFormat).image { _ in
            if let image = image {
                image.draw(in: CGRect(origin: .zero, size: frameInScreen.size))
            } else {
                UIColor(white: 0.30, alpha: 1.0).setFill()
                UIRectFill(CGRect(origin: .zero, size: frameInScreen.size))
            }
        }

        guard let cgImg = squareImg.cgImage else {
            completion()
            return
        }

        let shardOverlay = UIView(frame: bounds)
        shardOverlay.isUserInteractionEnabled = false
        shardOverlay.clipsToBounds = false
        addSubview(shardOverlay)
        bringSubviewToFront(headerBar)

        onHideSource()

        let tileW = frameInScreen.width / CGFloat(gridCols)
        let tileH = frameInScreen.height / CGFloat(gridRows)
        let cgTileW = CGFloat(cgImg.width) / CGFloat(gridCols)
        let cgTileH = CGFloat(cgImg.height) / CGFloat(gridRows)
        let centerOffset = CGFloat(gridCols - 1) / 2.0

        var shardViews: [(view: UIImageView, dx: CGFloat, dy: CGFloat, angle: CGFloat, endScale: CGFloat, delay: TimeInterval)] = []

        for r in 0..<gridRows {
            for c in 0..<gridCols {
                let cropRect = CGRect(
                    x: CGFloat(c) * cgTileW,
                    y: CGFloat(r) * cgTileH,
                    width: cgTileW,
                    height: cgTileH
                )
                guard let shardCG = cgImg.cropping(to: cropRect) else { continue }
                let shardFrame = CGRect(
                    x: frameInScreen.minX + CGFloat(c) * tileW,
                    y: frameInScreen.minY + CGFloat(r) * tileH,
                    width: tileW + 0.5,
                    height: tileH + 0.5
                )
                let iv = UIImageView(frame: shardFrame)
                iv.image = UIImage(cgImage: shardCG, scale: squareImg.scale, orientation: .up)
                iv.contentMode = .scaleToFill
                shardOverlay.addSubview(iv)

                let nx = CGFloat(c) - centerOffset
                let ny = CGFloat(r) - centerOffset
                let jitterX = CGFloat(((r * 7 + c * 13) % 11) - 5) * 3.2
                let jitterY = CGFloat(((r * 11 + c * 5) % 11) - 5) * 2.8
                let dx = nx * 16.0 + jitterX
                let dy = ny * 14.0 + 26.0 + jitterY
                let signRot: CGFloat = ((r + c) % 2 == 0) ? 1.0 : -1.0
                let angle = signRot * (0.45 + 0.16 * CGFloat((r + c * 2) % 5))
                let endScale = 0.25 + 0.06 * CGFloat((r * 3 + c) % 4)
                let delay = 0.012 * Double(r + c)
                shardViews.append((iv, dx, dy, angle, endScale, delay))
            }
        }

        let group = DispatchGroup()
        for shard in shardViews {
            group.enter()
            UIView.animate(
                withDuration: 0.44,
                delay: shard.delay,
                options: [.curveEaseOut],
                animations: {
                    let t = CGAffineTransform(translationX: shard.dx, y: shard.dy)
                        .rotated(by: shard.angle)
                        .scaledBy(x: shard.endScale, y: shard.endScale)
                    shard.view.transform = t
                    shard.view.alpha = 0.0
                },
                completion: { _ in
                    group.leave()
                }
            )
        }

        group.notify(queue: .main) {
            shardOverlay.removeFromSuperview()
            onCleanupSource()
            completion()
        }
    }

    func updateProgress(elapsed: TimeInterval, duration: TimeInterval, previewSeekTarget: TimeInterval? = nil) {
        if isLiveTrackMode || duration <= 0 {
            lastElapsed = max(0, elapsed)
            lastDuration = 1.0
            if barMode != .duration && barMode != .lyrics { return }
            progressWidthConstraint.constant = progressTrack.bounds.width
            elapsedLabel.text = formatTime(max(0, elapsed))
            remainingLabel.text = "LIVE"
            return
        }
        let safeDur = max(duration, 1.0)
        lastElapsed = elapsed
        lastDuration = safeDur
        lastLyricsSyncElapsed = elapsed
        lastLyricsSyncTimestamp = CACurrentMediaTime()
        updateLyricsPlaybackTime(elapsed)
        if barMode == .lyrics && !nowPlayingContainer.isHidden {
            layoutLyricItemsFrame(at: visualLyricPos, smoothElapsed: elapsed)
        }
        if barMode != .duration && barMode != .lyrics { return }
        let displayElapsed = previewSeekTarget ?? elapsed
        let ratio = CGFloat(min(max(displayElapsed / safeDur, 0.0), 1.0))
        progressWidthConstraint.constant = progressTrack.bounds.width * ratio
        elapsedLabel.text = formatTime(displayElapsed)
        remainingLabel.text = "-\(formatTime(max(0, safeDur - elapsed)))"
    }

    private func formatTime(_ sec: TimeInterval) -> String {
        let total = max(0, Int(sec))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    private func makeDefaultNoteArtwork() -> UIImage? {
        let size = CGSize(width: 240, height: 240)
        UIGraphicsBeginImageContextWithOptions(size, true, 1.0)
        theme.highlightTop.setFill()
        UIRectFill(CGRect(origin: .zero, size: size))
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 78, weight: .bold),
            .foregroundColor: UIColor.white
        ]
        let str = "♫"
        let strSize = str.size(withAttributes: attrs)
        str.draw(at: CGPoint(x: (size.width - strSize.width) / 2, y: (size.height - strSize.height) / 2), withAttributes: attrs)
        let img = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()
        return img
    }

    // MARK: - UITableViewDataSource
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return rows.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "IPodCell", for: indexPath) as! IPodMenuCell
        cell.configure(row: rows[indexPath.row], isSelected: indexPath.row == selectedIndex, isModernSettings: isModernSettingsMenu, theme: theme)
        return cell
    }

    private func makeSearchCoverImage() -> UIImage? {
        let size = CGSize(width: 100, height: 100)
        UIGraphicsBeginImageContextWithOptions(size, false, 0)
        defer { UIGraphicsEndImageContext() }

        let glyphColor: UIColor = theme == .obsidian
            ? UIColor(white: 0.92, alpha: 1.0)
            : theme.primaryText

        let lensCenter = CGPoint(x: 45.0, y: 45.0)
        let lensRadius: CGFloat = 15.0
        let lensPath = UIBezierPath(
            arcCenter: lensCenter,
            radius: lensRadius,
            startAngle: 0,
            endAngle: .pi * 2.0,
            clockwise: true
        )
        lensPath.lineWidth = 3.6
        glyphColor.setStroke()
        lensPath.stroke()

        let handlePath = UIBezierPath()
        let angle: CGFloat = .pi * 0.25
        handlePath.move(to: CGPoint(
            x: lensCenter.x + lensRadius * cos(angle),
            y: lensCenter.y + lensRadius * sin(angle)
        ))
        handlePath.addLine(to: CGPoint(x: 68.0, y: 68.0))
        handlePath.lineWidth = 4.2
        handlePath.lineCapStyle = .round
        handlePath.stroke()

        return UIGraphicsGetImageFromCurrentImageContext()
    }

    private func makeRefreshCoverImage() -> UIImage? {
        let size = CGSize(width: 100, height: 100)
        UIGraphicsBeginImageContextWithOptions(size, false, 0)
        defer { UIGraphicsEndImageContext() }

        let glyphColor: UIColor = theme == .obsidian
            ? UIColor(white: 0.92, alpha: 1.0)
            : theme.primaryText

        let center = CGPoint(x: size.width / 2.0, y: size.height / 2.0)
        let radius: CGFloat = 18.0
        let startAngle: CGFloat = -.pi * 0.25
        let endAngle: CGFloat = .pi * 1.45

        let arcPath = UIBezierPath(
            arcCenter: center,
            radius: radius,
            startAngle: startAngle,
            endAngle: endAngle,
            clockwise: true
        )
        arcPath.lineWidth = 3.6
        arcPath.lineCapStyle = .round
        glyphColor.setStroke()
        arcPath.stroke()

        // Arrowhead pointing clockwise at endAngle
        let tipX = center.x + radius * cos(endAngle)
        let tipY = center.y + radius * sin(endAngle)
        let tangentAngle = endAngle + .pi / 2.0
        let headLen: CGFloat = 9.0
        let wingAngle: CGFloat = .pi * 0.78

        let arrowPath = UIBezierPath()
        arrowPath.move(to: CGPoint(x: tipX + 2.8 * cos(tangentAngle), y: tipY + 2.8 * sin(tangentAngle)))
        arrowPath.addLine(to: CGPoint(x: tipX + headLen * cos(tangentAngle + wingAngle), y: tipY + headLen * sin(tangentAngle + wingAngle)))
        arrowPath.addLine(to: CGPoint(x: tipX + headLen * cos(tangentAngle - wingAngle), y: tipY + headLen * sin(tangentAngle - wingAngle)))
        arrowPath.close()
        glyphColor.setFill()
        arrowPath.fill()

        return UIGraphicsGetImageFromCurrentImageContext()
    }

    private func makeBrowseCoverImage() -> UIImage? {
        let size = CGSize(width: 100, height: 100)
        UIGraphicsBeginImageContextWithOptions(size, false, 0)
        defer { UIGraphicsEndImageContext() }

        let glyphColor: UIColor = theme == .obsidian
            ? UIColor(white: 0.92, alpha: 1.0)
            : theme.primaryText

        let center = CGPoint(x: size.width / 2.0, y: size.height / 2.0)
        let radius: CGFloat = 20.0

        let circle = UIBezierPath(
            arcCenter: center,
            radius: radius,
            startAngle: 0,
            endAngle: .pi * 2.0,
            clockwise: true
        )
        circle.lineWidth = 3.2
        glyphColor.setStroke()
        circle.stroke()

        // Compass needle (tilted 45 degrees)
        let needle = UIBezierPath()
        let angle: CGFloat = -.pi / 4.0
        let tipLen: CGFloat = 11.5
        let sideLen: CGFloat = 4.2
        let perpAngle = angle + .pi / 2.0

        let north = CGPoint(x: center.x + tipLen * cos(angle), y: center.y + tipLen * sin(angle))
        let south = CGPoint(x: center.x - tipLen * cos(angle), y: center.y - tipLen * sin(angle))
        let east = CGPoint(x: center.x + sideLen * cos(perpAngle), y: center.y + sideLen * sin(perpAngle))
        let west = CGPoint(x: center.x - sideLen * cos(perpAngle), y: center.y - sideLen * sin(perpAngle))

        // Filled top half
        needle.move(to: north)
        needle.addLine(to: east)
        needle.addLine(to: west)
        needle.close()
        glyphColor.setFill()
        needle.fill()

        // Outlined bottom half
        let southHalf = UIBezierPath()
        southHalf.move(to: south)
        southHalf.addLine(to: east)
        southHalf.addLine(to: west)
        southHalf.close()
        southHalf.lineWidth = 2.0
        southHalf.lineJoinStyle = .round
        glyphColor.setStroke()
        southHalf.stroke()

        return UIGraphicsGetImageFromCurrentImageContext()
    }

    private func makeNewPlaylistCoverImage() -> UIImage? {
        let size = CGSize(width: 100, height: 100)
        UIGraphicsBeginImageContextWithOptions(size, false, 0)
        defer { UIGraphicsEndImageContext() }

        let glyphColor: UIColor = theme == .obsidian
            ? UIColor(white: 0.92, alpha: 1.0)
            : theme.primaryText

        let ringRect = CGRect(x: 24.0, y: 24.0, width: 52.0, height: 52.0)
        let ringPath = UIBezierPath(ovalIn: ringRect)
        ringPath.lineWidth = 2.6
        glyphColor.withAlphaComponent(0.28).setStroke()
        ringPath.stroke()

        let plusPath = UIBezierPath()
        plusPath.move(to: CGPoint(x: 50.0, y: 36.0))
        plusPath.addLine(to: CGPoint(x: 50.0, y: 64.0))
        plusPath.move(to: CGPoint(x: 36.0, y: 50.0))
        plusPath.addLine(to: CGPoint(x: 64.0, y: 50.0))
        plusPath.lineWidth = 3.8
        plusPath.lineCapStyle = .round
        glyphColor.setStroke()
        plusPath.stroke()

        return UIGraphicsGetImageFromCurrentImageContext()
    }

    private func makePlaylistsCoverImage() -> UIImage? {
        let size = CGSize(width: 100, height: 100)
        UIGraphicsBeginImageContextWithOptions(size, false, 0)
        defer { UIGraphicsEndImageContext() }

        let glyphColor: UIColor = theme == .obsidian
            ? UIColor(white: 0.92, alpha: 1.0)
            : theme.primaryText

        let cardBack = UIBezierPath(roundedRect: CGRect(x: 28, y: 24, width: 46, height: 36), cornerRadius: 5)
        cardBack.lineWidth = 2.4
        glyphColor.withAlphaComponent(0.32).setStroke()
        cardBack.stroke()

        let listPath = UIBezierPath()
        for idx in 0..<3 {
            let y = 40.0 + CGFloat(idx) * 11.0
            listPath.move(to: CGPoint(x: 26.0, y: y))
            listPath.addLine(to: CGPoint(x: 56.0, y: y))
        }
        listPath.lineWidth = 3.4
        listPath.lineCapStyle = .round
        glyphColor.setStroke()
        listPath.stroke()

        // Music note accent on top-right
        let stem = UIBezierPath()
        stem.move(to: CGPoint(x: 68.0, y: 63.0))
        stem.addLine(to: CGPoint(x: 68.0, y: 40.0))
        stem.addLine(to: CGPoint(x: 75.0, y: 43.0))
        stem.lineWidth = 3.0
        stem.lineCapStyle = .round
        stem.lineJoinStyle = .round
        stem.stroke()

        let head = UIBezierPath(ovalIn: CGRect(x: 59.5, y: 58.0, width: 9.5, height: 7.5))
        glyphColor.setFill()
        head.fill()

        return UIGraphicsGetImageFromCurrentImageContext()
    }

    private func coverVideoBadge(for track: IPodTrack) -> (text: String?, isLive: Bool) {
        guard track.id.hasPrefix("ytvideo_") else { return (nil, false) }
        if track.duration > 0 {
            return (formatTime(track.duration), false)
        }
        return ("LIVE", true)
    }

    // MARK: - UICollectionViewDataSource & Delegate (Cover Flow)
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        return coverItems.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "CoverCell", for: indexPath) as! IPodCoverFlowCell
        switch coverItems[indexPath.item] {
        case .track(let track):
            let picked = (isCoverPickerMode && coverPickerSelectedIds.contains(track.id))
                || (showPinnedCheckmark && coverPinnedIds.contains(track.id))
            let badge = coverVideoBadge(for: track)
            let dateBadge = isCoverVideoMode ? videoPublishedBadges[track.id] : nil
            cell.configure(
                image: track.artworkImage ?? makeDefaultNoteArtwork(),
                showReflection: true,
                isPickerSelected: picked,
                accentColor: theme.highlightTop,
                videoBadgeText: badge.text,
                isLiveBadge: badge.isLive,
                liveBadgeColor: theme.highlightBottom,
                isVideoAspect: isCoverVideoMode,
                videoDateText: dateBadge
            )
        case .playlist(let group):
            let img = group.coverImage ?? group.tracks.first?.artworkImage ?? makeDefaultNoteArtwork()
            cell.configure(image: img, showReflection: true, isVideoAspect: false)
        case .playlistsCard:
            cell.configure(image: makePlaylistsCoverImage(), showReflection: false, isVideoAspect: false)
        case .newPlaylist:
            cell.configure(image: makeNewPlaylistCoverImage(), showReflection: false, isVideoAspect: false)
        case .search:
            let icon = coverLeadingIsBrowse ? makeBrowseCoverImage() : makeSearchCoverImage()
            cell.configure(image: icon, showReflection: false, isVideoAspect: isCoverVideoMode)
        case .refresh:
            let icon = coverRefreshUseBrowseIcon ? makeBrowseCoverImage() : makeRefreshCoverImage()
            cell.configure(image: icon, showReflection: false, isVideoAspect: isCoverVideoMode)
        }
        if hiddenCoverReturnIndex == indexPath.item {
            cell.coverImageView.alpha = 0.0
            if !cell.reflectionImageView.isHidden {
                cell.reflectionClipHeightConstraint.constant = 76.0
                cell.reflectionImageView.alpha = 0.34
                cell.reflectionImageView.transform = CGAffineTransform(scaleX: 1.0, y: -1.0)
                cell.setReflectionRevealed(false, animated: false)
            }
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard isCoverFlowActive else { return }
        applyCoverFlowTransform(for: cell)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === coverCollectionView else { return }
        applyCoverFlowTransforms()
    }
}