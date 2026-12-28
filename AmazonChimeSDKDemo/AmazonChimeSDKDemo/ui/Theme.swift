//
//  Theme.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import UIKit

// Design tokens, shared with the other demo apps, and the small components built from them. Every
// colour has a dark and a light value; Appearance (Match system by default) picks one.

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    /// `#rrggbb`; nil when malformed.
    convenience init?(hexString: String) {
        let trimmed = hexString.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "")
        guard trimmed.count == 6, let value = UInt32(trimmed, radix: 16) else { return nil }
        self.init(hex: value)
    }
}

enum Palette {
    private static func dynamic(dark: UInt32, light: UInt32) -> UIColor {
        UIColor { traits in traits.userInterfaceStyle == .light ? UIColor(hex: light) : UIColor(hex: dark) }
    }

    static let bg = dynamic(dark: 0x0F1115, light: 0xF4F5F8)
    static let bgElevated = dynamic(dark: 0x171A21, light: 0xFFFFFF)
    static let bgSunken = dynamic(dark: 0x0A0C10, light: 0xE9EBF0)
    static let surface = dynamic(dark: 0x1E222B, light: 0xFFFFFF)
    static let surfaceHover = dynamic(dark: 0x262B36, light: 0xEEF1F6)
    static let surfaceActive = dynamic(dark: 0x2F3542, light: 0xE2E7F0)
    static let border = dynamic(dark: 0x2B313D, light: 0xD9DEE8)
    static let controlOff = dynamic(dark: 0x646D80, light: 0x848D9E)
    static let text = dynamic(dark: 0xE8EAF0, light: 0x171A21)
    static let textMuted = dynamic(dark: 0x9AA3B2, light: 0x5F6878)
    static let tileBg = dynamic(dark: 0x11141A, light: 0x1E222B)
    static let tileFg = UIColor(hex: 0xC7CCD6)
    static let accent = dynamic(dark: 0x4F8CFF, light: 0x2563EB)
    static let accentStrong = UIColor(hex: 0x2563EB)
    static let accentStronger = UIColor(hex: 0x1D4ED8)
    static let accentContrast = UIColor.white
    static let danger = UIColor(hex: 0xE5484D)
    static let dangerStrong = UIColor(hex: 0xD93A40)
    static let dangerStronger = UIColor(hex: 0xB91C1C)
    static let success = UIColor(hex: 0x2FBF71)
    static let warning = UIColor(hex: 0xF5A524)
    static let onMedia = UIColor.white
    static let mediaScrim = UIColor(white: 0, alpha: 0.55)
    static let mediaScrimStrong = UIColor(white: 0, alpha: 0.75)
    static let speakers: [UIColor] = [0x7FB3FF, 0xFFB86B, 0x8EE6A3, 0xFF8FA3, 0xD7A6FF, 0x6FE3E0, 0xFFE27A, 0xF0A1FF]
        .map { UIColor(hex: $0) }

    // Translucent tints of the status colours.
    static let dangerTint = UIColor(hex: 0xE5484D, alpha: 0.16)
    static let accentTint = UIColor(hex: 0x4F8CFF, alpha: 0.18)
    static let warningTint = UIColor(hex: 0xF5A524, alpha: 0.12)
    static let successTint = UIColor(hex: 0x2FBF71, alpha: 0.12)
    static let dangerTintPressed = UIColor(hex: 0xE5484D, alpha: 0.12)
    static let warningTintStrong = UIColor(hex: 0xF5A524, alpha: 0.22)

    /// Avatar circle: the hue at 42 % saturation and 32 % lightness (HSL).
    static func avatar(hue: Int) -> UIColor {
        // HSL -> HSB: b = l + s*min(l, 1-l); s' = 2(1 - l/b)
        let l: CGFloat = 0.32, s: CGFloat = 0.42
        let b = l + s * min(l, 1 - l)
        let sat = b == 0 ? 0 : 2 * (1 - l / b)
        return UIColor(hue: CGFloat(hue) / 360, saturation: sat, brightness: b, alpha: 1)
    }
}

enum Metrics {
    static let radiusS: CGFloat = 6
    static let radiusM: CGFloat = 10
    static let radiusL: CGFloat = 16
    static let space1: CGFloat = 4
    static let space2: CGFloat = 8
    static let space3: CGFloat = 12
    static let space4: CGFloat = 16
    static let space5: CGFloat = 24
    static let space6: CGFloat = 32
}

/// Text fonts follow Dynamic Type up to 1.6x their base size.
enum Fonts {
    static func scaled(_ font: UIFont) -> UIFont {
        UIFontMetrics.default.scaledFont(for: font, maximumPointSize: font.pointSize * 1.6)
    }

    static func body(_ size: CGFloat = 14, _ weight: UIFont.Weight = .regular) -> UIFont {
        scaled(UIFont.systemFont(ofSize: size, weight: weight))
    }

    static func mono(_ size: CGFloat = 12) -> UIFont {
        scaled(UIFont.monospacedSystemFont(ofSize: size, weight: .regular))
    }

    static func digits(_ size: CGFloat = 12, _ weight: UIFont.Weight = .regular) -> UIFont {
        scaled(UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight))
    }

    static func italic(_ size: CGFloat = 14) -> UIFont {
        scaled(UIFont.italicSystemFont(ofSize: size))
    }

    /// Unscaled, for text sized to a fixed shape (avatar initials, count badges).
    static func fixed(_ size: CGFloat, _ weight: UIFont.Weight = .regular) -> UIFont {
        UIFont.systemFont(ofSize: size, weight: weight)
    }

    static var cardTitle: UIFont { body(22, .semibold) }
    static var dialogTitle: UIFont { body(17, .semibold) }
    static var fieldLabel: UIFont { body(12, .semibold) }
    static var help: UIFont { body(11) }
    static var small: UIFont { body(12) }
    static var sectionHeader: UIFont { body(11, .semibold) }
}

/// SF Symbols for the demo's icon names. Every name falls back to an SF Symbols 1 glyph,
/// since the deployment target is iOS 14 (SF Symbols 2) and some names are newer.
enum Icon {
    static func image(_ names: [String], size: CGFloat = 20, weight: UIImage.SymbolWeight = .regular) -> UIImage? {
        let configuration = UIImage.SymbolConfiguration(pointSize: size, weight: weight)
        for name in names {
            if let image = UIImage(systemName: name, withConfiguration: configuration) {
                return image
            }
        }
        return nil
    }

    static func mic(_ s: CGFloat = 20) -> UIImage? { image(["mic.fill"], size: s) }
    static func micOutline(_ s: CGFloat = 20) -> UIImage? { image(["mic"], size: s) }
    static func micOff(_ s: CGFloat = 20) -> UIImage? { image(["mic.slash.fill"], size: s) }
    static func video(_ s: CGFloat = 20) -> UIImage? { image(["video.fill"], size: s) }
    static func videoOff(_ s: CGFloat = 20) -> UIImage? { image(["video.slash.fill"], size: s) }
    static func screenShare(_ s: CGFloat = 20) -> UIImage? { image(["rectangle.on.rectangle"], size: s) }
    static func screenShareOff(_ s: CGFloat = 20) -> UIImage? { image(["rectangle.on.rectangle.slash", "xmark.rectangle"], size: s) }
    static func hand(_ s: CGFloat = 20) -> UIImage? { image(["hand.raised.fill", "hand.raised", "hand.thumbsup.fill"], size: s) }
    static func users(_ s: CGFloat = 20) -> UIImage? { image(["person.2.fill"], size: s) }
    static func chat(_ s: CGFloat = 20) -> UIImage? { image(["message.fill", "bubble.left.fill"], size: s) }
    static func ellipsis(_ s: CGFloat = 20) -> UIImage? { image(["ellipsis"], size: s) }
    static func ellipsisVertical(_ s: CGFloat = 16) -> UIImage? { image(["ellipsis.vertical", "ellipsis"], size: s) }
    static func logOut(_ s: CGFloat = 20) -> UIImage? { image(["rectangle.portrait.and.arrow.right", "arrow.right.square"], size: s) }
    static func phoneOff(_ s: CGFloat = 20) -> UIImage? { image(["phone.down.fill"], size: s) }
    static func info(_ s: CGFloat = 16) -> UIImage? { image(["info.circle"], size: s) }
    static func wifiLow(_ s: CGFloat = 14) -> UIImage? { image(["wifi.exclamationmark", "wifi"], size: s) }
    static func wifiOff(_ s: CGFloat = 14) -> UIImage? { image(["wifi.slash"], size: s) }
    static func pin(_ s: CGFloat = 16) -> UIImage? { image(["pin.fill"], size: s) }
    static func pinOff(_ s: CGFloat = 16) -> UIImage? { image(["pin.slash.fill", "pin.slash"], size: s) }
    static func pause(_ s: CGFloat = 16) -> UIImage? { image(["pause.fill"], size: s) }
    static func play(_ s: CGFloat = 16) -> UIImage? { image(["play.fill"], size: s) }
    static func eye(_ s: CGFloat = 16) -> UIImage? { image(["eye"], size: s) }
    static func eyeOff(_ s: CGFloat = 16) -> UIImage? { image(["eye.slash"], size: s) }
    static func flip(_ s: CGFloat = 16) -> UIImage? {
        image(["arrow.left.and.right.righttriangle.left.righttriangle.right", "arrow.left.and.right"], size: s)
    }
    static func captions(_ s: CGFloat = 16) -> UIImage? { image(["captions.bubble", "text.bubble"], size: s) }
    static func captionsOff(_ s: CGFloat = 16) -> UIImage? { image(["captions.bubble.fill", "xmark.circle"], size: s) }
    static func settings(_ s: CGFloat = 20) -> UIImage? { image(["gearshape", "gear"], size: s) }
    static func code(_ s: CGFloat = 16) -> UIImage? { image(["chevron.left.slash.chevron.right", "curlybraces", "chevron.left.forwardslash.chevron.right"], size: s) }
    static func activity(_ s: CGFloat = 16) -> UIImage? { image(["waveform.path.ecg"], size: s) }
    static func layoutTop(_ s: CGFloat = 16) -> UIImage? { image(["rectangle.split.1x2", "rectangle.grid.1x2"], size: s) }
    static func layoutGrid(_ s: CGFloat = 16) -> UIImage? { image(["square.grid.2x2"], size: s) }
    static func focus(_ s: CGFloat = 16) -> UIImage? { image(["viewfinder"], size: s) }
    static func sliders(_ s: CGFloat = 16) -> UIImage? { image(["slider.horizontal.3"], size: s) }
    static func listNumber(_ s: CGFloat = 16) -> UIImage? { image(["list.number"], size: s) }
    static func film(_ s: CGFloat = 16) -> UIImage? { image(["film"], size: s) }
    static func sparkles(_ s: CGFloat = 20) -> UIImage? { image(["sparkles", "wand.and.stars"], size: s) }
    static func check(_ s: CGFloat = 16) -> UIImage? { image(["checkmark"], size: s, weight: .semibold) }
    static func chevronDown(_ s: CGFloat = 12) -> UIImage? { image(["chevron.down"], size: s, weight: .semibold) }
    static func chevronRight(_ s: CGFloat = 12) -> UIImage? { image(["chevron.right"], size: s, weight: .semibold) }
    static func chevronLeft(_ s: CGFloat = 16) -> UIImage? { image(["chevron.left"], size: s, weight: .semibold) }
    static func triangleAlert(_ s: CGFloat = 14) -> UIImage? { image(["exclamationmark.triangle.fill"], size: s) }
    static func volume(_ s: CGFloat = 16) -> UIImage? { image(["speaker.wave.2.fill", "speaker.2.fill"], size: s) }
    static func volumeOff(_ s: CGFloat = 16) -> UIImage? { image(["speaker.slash.fill"], size: s) }
    static func audioLines(_ s: CGFloat = 16) -> UIImage? { image(["waveform"], size: s) }
    static func circleDot(_ s: CGFloat = 16) -> UIImage? { image(["record.circle", "smallcircle.fill.circle"], size: s) }
    static func copy(_ s: CGFloat = 14) -> UIImage? { image(["doc.on.doc"], size: s) }
    static func shareUp(_ s: CGFloat = 14) -> UIImage? { image(["square.and.arrow.up"], size: s) }
    static func imagePlus(_ s: CGFloat = 20) -> UIImage? { image(["photo.badge.plus", "plus.rectangle.on.rectangle"], size: s) }
    static func close(_ s: CGFloat = 14) -> UIImage? { image(["xmark"], size: s, weight: .semibold) }
    static func send(_ s: CGFloat = 18) -> UIImage? { image(["paperplane.fill"], size: s) }
    static func crown(_ s: CGFloat = 16) -> UIImage? { image(["crown.fill", "star.fill"], size: s) }
    static func globe(_ s: CGFloat = 14) -> UIImage? { image(["globe"], size: s) }
    static func phone(_ s: CGFloat = 16) -> UIImage? { image(["iphone", "apps.iphone"], size: s) }
    static func broadcast(_ s: CGFloat = 16) -> UIImage? { image(["dot.radiowaves.left.and.right", "antenna.radiowaves.left.and.right"], size: s) }
}

/// Haptic feedback for the main actions.
enum Haptics {
    /// Mute, camera, join.
    static func toggle() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    /// Reactions and raise / lower hand.
    static func light() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    /// Leave or end the meeting.
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    /// A sheet dragged past its dismiss point.
    static func tick() { UIImpactFeedbackGenerator(style: .rigid).impactOccurred() }
}

extension UIView {
    /// At least a 44 x 44 pt hit area around a smaller control.
    func pointInMinimumTarget(_ point: CGPoint) -> Bool {
        bounds.insetBy(dx: min(0, (bounds.width - 44) / 2), dy: min(0, (bounds.height - 44) / 2)).contains(point)
    }

    /// How much of this view, from its bottom edge, the keyboard in a keyboard frame notification covers.
    /// The frame is in screen coordinates; a floating iPad keyboard, narrower than the view, covers none.
    func keyboardOverlap(_ notification: Notification) -> CGFloat {
        guard let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return 0 }
        let keyboard = convert(frame, from: window?.screen.coordinateSpace ?? UIScreen.main.coordinateSpace)
        guard keyboard.width >= bounds.width - 1 else { return 0 }
        return max(0, bounds.maxY - keyboard.minY)
    }
}

enum ButtonStyle {
    case primary, ghost, danger, ghostDanger, plain, scrim
}

/// The demo's button and its variants, without iOS 15 `UIButton.Configuration`.
final class DemoButton: UIButton {
    let style: ButtonStyle
    private let large: Bool
    private let small: Bool

    init(_ title: String?, style: ButtonStyle, large: Bool = false, small: Bool = false, icon: UIImage? = nil) {
        self.style = style
        self.large = large
        self.small = small
        super.init(frame: .zero)
        setTitle(title, for: .normal)
        if let icon = icon {
            setImage(icon.withRenderingMode(.alwaysTemplate), for: .normal)
            if title != nil {
                imageEdgeInsets = UIEdgeInsets(top: 0, left: -4, bottom: 0, right: 4)
            }
        }
        titleLabel?.font = Fonts.body(large ? 15 : (small ? 12 : 14), .semibold)
        titleLabel?.adjustsFontForContentSizeCategory = true
        titleLabel?.lineBreakMode = .byTruncatingTail
        layer.cornerRadius = Metrics.radiusM
        layer.borderWidth = (style == .ghost || style == .ghostDanger) ? 1 : 0
        let v: CGFloat = large ? 12 : (small ? 5 : 9)
        let h: CGFloat = large ? 18 : (small ? 10 : 14)
        contentEdgeInsets = UIEdgeInsets(top: v, left: h + (icon != nil && title != nil ? 4 : 0), bottom: v, right: h)
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isHighlighted: Bool { didSet { applyColors() } }
    override var isEnabled: Bool { didSet { alpha = isEnabled ? 1 : 0.5 } }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { pointInMinimumTarget(point) }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyColors()
    }

    private func applyColors() {
        let foreground: UIColor
        let background: UIColor
        switch style {
        case .primary:
            foreground = Palette.accentContrast
            background = isHighlighted ? Palette.accentStronger : Palette.accentStrong
        case .danger:
            foreground = Palette.accentContrast
            background = isHighlighted ? Palette.dangerStronger : Palette.dangerStrong
        case .ghost:
            foreground = Palette.text
            background = isHighlighted ? Palette.surfaceHover : .clear
        case .ghostDanger:
            foreground = Palette.danger
            background = isHighlighted ? Palette.dangerTintPressed : .clear
        case .plain:
            foreground = Palette.text
            background = isHighlighted ? Palette.surfaceHover : Palette.surface
        case .scrim:
            foreground = Palette.onMedia
            background = isHighlighted ? Palette.mediaScrimStrong : Palette.mediaScrim
        }
        setTitleColor(foreground, for: .normal)
        tintColor = foreground
        backgroundColor = background
        layer.borderColor = Palette.border.resolvedColor(with: traitCollection).cgColor
    }
}

/// Icon-only square button, 34 pt.
final class IconButton: UIButton {
    init(_ image: UIImage?, label: String, size: CGFloat = 34, tint: UIColor = Palette.text) {
        super.init(frame: .zero)
        setImage(image?.withRenderingMode(.alwaysTemplate), for: .normal)
        tintColor = tint
        accessibilityLabel = label
        layer.cornerRadius = Metrics.radiusM
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: size).isActive = true
        heightAnchor.constraint(equalToConstant: size).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isHighlighted: Bool {
        didSet { backgroundColor = isHighlighted ? Palette.surfaceHover : .clear }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { pointInMinimumTarget(point) }
}

/// Card: elevated surface, 1 pt border, 16 pt radius, soft shadow.
class CardView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Palette.bgElevated
        layer.cornerRadius = Metrics.radiusL
        layer.borderWidth = 1
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.3
        layer.shadowRadius = 12
        layer.shadowOffset = CGSize(width: 0, height: 8)
        updateBorder()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateBorder()
    }

    private func updateBorder() {
        layer.borderColor = Palette.border.resolvedColor(with: traitCollection).cgColor
        layer.shadowOpacity = traitCollection.userInterfaceStyle == .light ? 0.14 : 0.35
    }
}

/// Small rounded count badge, hidden when empty.
final class BadgeLabel: UILabel {
    init() {
        super.init(frame: .zero)
        font = Fonts.fixed(11, .semibold)
        textAlignment = .center
        textColor = Palette.text
        backgroundColor = Palette.surfaceActive
        layer.cornerRadius = 9
        layer.masksToBounds = true
        isHidden = true
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 18).isActive = true
        widthAnchor.constraint(greaterThanOrEqualToConstant: 18).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + 12, height: 18)
    }

    func setCount(_ count: Int) {
        text = count > 0 ? "\(count)" : nil
        isHidden = count <= 0
    }
}

/// 44 pt round toggle over the preview.
final class RoundToggle: UIButton {
    enum Look { case on, off, feature }
    private let dot = UIView()

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 44).isActive = true
        heightAnchor.constraint(equalToConstant: 44).isActive = true
        layer.cornerRadius = 22
        layer.borderWidth = 1
        layer.borderColor = UIColor(white: 1, alpha: 0.16).cgColor
        tintColor = .white
        dot.backgroundColor = Palette.warning
        dot.layer.cornerRadius = 5
        dot.isHidden = true
        dot.isUserInteractionEnabled = false
        addSubview(dot)
        dot.frame = CGRect(x: 32, y: 2, width: 10, height: 10)
        apply(.on, image: nil, problem: false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isEnabled: Bool { didSet { alpha = isEnabled ? 1 : 0.5 } }

    func apply(_ state: Look, image: UIImage?, problem: Bool) {
        setImage(image?.withRenderingMode(.alwaysTemplate), for: .normal)
        switch state {
        case .on: backgroundColor = Palette.mediaScrim
        case .off: backgroundColor = Palette.dangerStrong
        case .feature: backgroundColor = Palette.accentStrong
        }
        dot.isHidden = !problem
    }
}

/// Horizontal level meter: 6 pt track, success-green bar.
final class LevelBar: UIView {
    private let bar = UIView()
    private var fraction: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Palette.border
        layer.cornerRadius = 3
        clipsToBounds = true
        bar.backgroundColor = Palette.success
        addSubview(bar)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 6).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func setLevel(percent: Double) {
        fraction = CGFloat(max(0, min(100, percent)) / 100)
        UIView.animate(withDuration: 0.033, delay: 0, options: [.curveLinear, .beginFromCurrentState]) {
            self.layoutBar()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutBar()
    }

    private func layoutBar() {
        bar.frame = CGRect(x: 0, y: 0, width: bounds.width * fraction, height: bounds.height)
    }
}

/// Indeterminate 4 pt progress bar.
final class ProgressStrip: UIView {
    private let bar = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Palette.border
        layer.cornerRadius = 2
        clipsToBounds = true
        bar.backgroundColor = Palette.accent
        addSubview(bar)
        isHidden = true
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 4).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// A sliding bar; with Reduce Motion a full-width bar that pulses.
    func setRunning(_ running: Bool, label: String) {
        if running && isHidden {
            UIAccessibility.post(notification: .announcement, argument: label)
        }
        isHidden = !running
        accessibilityLabel = label
        bar.layer.removeAllAnimations()
        bar.alpha = 1
        guard running else { return }
        layoutIfNeeded()
        let width = max(bounds.width, 100)
        if UIAccessibility.isReduceMotionEnabled {
            bar.frame = CGRect(x: 0, y: 0, width: width, height: 4)
            UIView.animate(withDuration: 0.9, delay: 0, options: [.repeat, .autoreverse, .curveEaseInOut]) {
                self.bar.alpha = 0.35
            }
            return
        }
        bar.frame = CGRect(x: -width * 0.4, y: 0, width: width * 0.4, height: 4)
        UIView.animate(withDuration: 1.1, delay: 0, options: [.repeat, .curveEaseInOut]) {
            self.bar.frame.origin.x = width
        }
    }
}

/// Mic icon whose capsule fills bottom-up with the live level.
final class MicLevelIcon: UIView {
    private let outline = UIImageView()
    private let fill = UIImageView()
    private let fillMask = CALayer()
    private let size: CGFloat
    private(set) var level: Double = 0

    init(size: CGFloat = 22, tint: UIColor = Palette.text) {
        self.size = size
        super.init(frame: .zero)
        outline.image = Icon.micOutline(size)?.withRenderingMode(.alwaysTemplate)
        outline.tintColor = tint
        fill.image = Icon.mic(size)?.withRenderingMode(.alwaysTemplate)
        fill.tintColor = Palette.success
        fillMask.backgroundColor = UIColor.black.cgColor
        fill.layer.mask = fillMask
        for view in [fill, outline] {
            view.contentMode = .center
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            NSLayoutConstraint.activate([
                view.centerXAnchor.constraint(equalTo: centerXAnchor),
                view.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        }
        isUserInteractionEnabled = false
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: size + 4).isActive = true
        heightAnchor.constraint(equalToConstant: size + 4).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    var outlineTint: UIColor {
        get { outline.tintColor }
        set { outline.tintColor = newValue }
    }

    func setLevel(_ value: Double) {
        level = max(0, min(1, value))
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The capsule is about the top 62% of the glyph; clip the filled glyph to that band, from the bottom.
        let bounds = fill.bounds
        let capsuleHeight = bounds.height * 0.62
        let filled = capsuleHeight * CGFloat(level)
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.1)
        fillMask.frame = CGRect(x: 0, y: capsuleHeight - filled, width: bounds.width, height: filled)
        CATransaction.commit()
    }
}

/// Picker-like row button (device page): leading icon, value, trailing chevron.
final class SelectButton: UIControl {
    let valueLabel = UILabel()
    private let iconView = UIImageView()
    private let chevron = UIImageView()

    init(icon: UIImage?, trailingRight: Bool = false) {
        super.init(frame: .zero)
        backgroundColor = Palette.surface
        layer.cornerRadius = Metrics.radiusS
        layer.borderWidth = 1
        iconView.image = icon?.withRenderingMode(.alwaysTemplate)
        iconView.tintColor = Palette.textMuted
        iconView.contentMode = .center
        valueLabel.font = Fonts.body(16)
        valueLabel.adjustsFontForContentSizeCategory = true
        valueLabel.textColor = Palette.text
        valueLabel.lineBreakMode = .byTruncatingTail
        chevron.image = (trailingRight ? Icon.chevronRight() : Icon.chevronDown())?.withRenderingMode(.alwaysTemplate)
        chevron.tintColor = Palette.textMuted
        chevron.contentMode = .center
        let stack = UIStackView(arrangedSubviews: [iconView, valueLabel, chevron])
        stack.spacing = 10
        stack.alignment = .center
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            iconView.widthAnchor.constraint(equalToConstant: 18),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isHighlighted: Bool { didSet { backgroundColor = isHighlighted ? Palette.surfaceHover : Palette.surface } }
    override var isEnabled: Bool { didSet { alpha = isEnabled ? 1 : 0.55 } }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateColors()
    }

    private func updateColors() {
        layer.borderColor = Palette.border.resolvedColor(with: traitCollection).cgColor
    }

    func setValue(_ text: String, accessibilityName: String) {
        valueLabel.text = text
        accessibilityLabel = "\(accessibilityName): \(text)"
    }
}

/// Status pill (join card meeting status, header indicators).
final class PillLabel: UIView {
    let label = UILabel()
    private let dot = UIView()

    init() {
        super.init(frame: .zero)
        layer.cornerRadius = Metrics.radiusM
        layer.borderWidth = 1
        label.font = Fonts.body(13)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        dot.layer.cornerRadius = 4
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.widthAnchor.constraint(equalToConstant: 8).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 8).isActive = true
        let stack = UIStackView(arrangedSubviews: [dot, label])
        stack.spacing = 8
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .staticText
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    enum Kind { case live, warning, plain }

    func show(_ text: String, kind: Kind) {
        label.text = text
        accessibilityLabel = text
        dot.isHidden = kind != .live
        dot.layer.removeAllAnimations()
        switch kind {
        case .live:
            backgroundColor = Palette.successTint
            layer.borderColor = Palette.success.withAlphaComponent(0.45).cgColor
            label.textColor = Palette.text
            dot.backgroundColor = Palette.success
            dot.alpha = 1
            if !UIAccessibility.isReduceMotionEnabled {
                // Its own timing, also when shown inside another animation block.
                UIView.animate(withDuration: 1, delay: 0,
                               options: [.repeat, .autoreverse, .overrideInheritedDuration, .overrideInheritedCurve]) {
                    self.dot.alpha = 0.4
                }
            }
        case .warning:
            backgroundColor = Palette.warningTint
            layer.borderColor = Palette.warning.withAlphaComponent(0.45).cgColor
            label.textColor = Palette.text
        case .plain:
            backgroundColor = .clear
            layer.borderColor = UIColor.clear.cgColor
            label.textColor = Palette.textMuted
        }
    }
}

extension UIView {
    func pinEdges(to other: UIView, insets: UIEdgeInsets = .zero) {
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: other.leadingAnchor, constant: insets.left),
            trailingAnchor.constraint(equalTo: other.trailingAnchor, constant: -insets.right),
            topAnchor.constraint(equalTo: other.topAnchor, constant: insets.top),
            bottomAnchor.constraint(equalTo: other.bottomAnchor, constant: -insets.bottom),
        ])
    }

    func pinEdges(to guide: UILayoutGuide, insets: UIEdgeInsets = .zero) {
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: insets.left),
            trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -insets.right),
            topAnchor.constraint(equalTo: guide.topAnchor, constant: insets.top),
            bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -insets.bottom),
        ])
    }
}

extension UILabel {
    static func make(_ text: String? = nil, font: UIFont = Fonts.body(), color: UIColor = Palette.text,
                     lines: Int = 1, align: NSTextAlignment = .natural) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = font
        label.adjustsFontForContentSizeCategory = true
        label.textColor = color
        label.numberOfLines = lines
        label.textAlignment = align
        return label
    }
}

/// The demo's text field: 16 pt text.
final class DemoTextField: UITextField {
    override init(frame: CGRect) {
        super.init(frame: frame)
        font = Fonts.body(16)
        adjustsFontForContentSizeCategory = true
        textColor = Palette.text
        backgroundColor = Palette.surface
        layer.cornerRadius = Metrics.radiusS
        layer.borderWidth = 1
        autocorrectionType = .no
        autocapitalizationType = .none
        clearButtonMode = .whileEditing
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        updateBorder()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func textRect(forBounds bounds: CGRect) -> CGRect { bounds.insetBy(dx: 10, dy: 9) }
    // From UIKit's own rect, which leaves room for the clear button.
    override func editingRect(forBounds bounds: CGRect) -> CGRect { super.editingRect(forBounds: bounds).insetBy(dx: 10, dy: 9) }

    @discardableResult
    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        updateBorder()
        return result
    }

    @discardableResult
    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        updateBorder()
        return result
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateBorder()
    }

    func setMutedPlaceholder(_ text: String) {
        attributedPlaceholder = NSAttributedString(string: text, attributes: [.foregroundColor: Palette.textMuted])
    }

    private func updateBorder() {
        layer.borderWidth = isFirstResponder ? 2 : 1
        layer.borderColor = (isFirstResponder ? Palette.accent : Palette.border).resolvedColor(with: traitCollection).cgColor
    }
}

/// The demo's multi-line text field: monospaced, with no autocorrection or smart punctuation so pasted JSON
/// stays as it is, seven lines tall (it scrolls beyond), and a Done bar since Return adds a line.
final class DemoTextView: UITextView, UITextViewDelegate {
    var onBeginEditing: (() -> Void)?
    var onEndEditing: (() -> Void)?

    init() {
        super.init(frame: .zero, textContainer: nil)
        font = Fonts.mono(12)
        adjustsFontForContentSizeCategory = true
        textColor = Palette.text
        backgroundColor = Palette.surface
        layer.cornerRadius = Metrics.radiusS
        textContainerInset = UIEdgeInsets(top: 9, left: 6, bottom: 9, right: 6)
        autocorrectionType = .no
        autocapitalizationType = .none
        spellCheckingType = .no
        smartQuotesType = .no
        smartDashesType = .no
        keyboardType = .asciiCapable
        delegate = self
        let bar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        bar.items = [UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
                     UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
                         self?.resignFirstResponder()
                     })]
        inputAccessoryView = bar
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: ceil((font?.lineHeight ?? 15) * 7) + 18).isActive = true
        updateBorder()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func textViewDidBeginEditing(_ textView: UITextView) {
        updateBorder()
        onBeginEditing?()
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        updateBorder()
        onEndEditing?()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateBorder()
    }

    private func updateBorder() {
        layer.borderWidth = isFirstResponder ? 2 : 1
        layer.borderColor = (isFirstResponder ? Palette.accent : Palette.border).resolvedColor(with: traitCollection).cgColor
    }
}
