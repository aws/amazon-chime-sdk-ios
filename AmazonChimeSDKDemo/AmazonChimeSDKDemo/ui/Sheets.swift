//
//  Sheets.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import UIKit

// Menus are bottom sheets on phones; dialogs are centred cards.
// Both are custom because iOS 14 has no sheet detents.

struct SheetAction {
    var title: String
    var detail: String?
    var icon: UIImage?
    /// nil = not checkable; true/false = check mark shown / hidden.
    var checked: Bool?
    var enabled = true
    var destructive = false
    /// Leave the sheet open after the tap (checkable toggles that update in place).
    var keepOpen = false
    var identifier: String?
    var handler: () -> Void

    init(_ title: String, detail: String? = nil, icon: UIImage? = nil, checked: Bool? = nil, enabled: Bool = true,
         destructive: Bool = false, keepOpen: Bool = false, identifier: String? = nil, handler: @escaping () -> Void) {
        self.title = title
        self.detail = detail
        self.icon = icon
        self.checked = checked
        self.enabled = enabled
        self.destructive = destructive
        self.keepOpen = keepOpen
        self.identifier = identifier
        self.handler = handler
    }
}

enum SheetItem {
    case header(String)
    case separator
    case note(String)
    /// A row that shows a value and cannot be tapped.
    case info(String, detail: String?, icon: UIImage?, identifier: String?)
    case action(SheetAction)
    case custom(UIView)
}

final class SheetViewController: UIViewController {
    private let titleText: String?
    private let items: [SheetItem]
    private let dimming = UIControl()
    private let sheet = UIView()
    private let stack = UIStackView()
    var onClose: (() -> Void)?
    private static let duration: TimeInterval = 0.25
    private var pastDismissPoint = false

    init(title: String?, items: [SheetItem]) {
        self.titleText = title
        self.items = items
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Presented without a system transition: the sheet slides and the backdrop fades in one animation.
    static func present(from presenter: UIViewController, title: String?, items: [SheetItem],
                        onClose: (() -> Void)? = nil) {
        let sheet = SheetViewController(title: title, items: items)
        sheet.onClose = onClose
        presenter.topmostPresented().present(sheet, animated: false)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        dimming.backgroundColor = Palette.mediaScrim
        dimming.alpha = 0
        dimming.addAction(UIAction { [weak self] _ in self?.close() }, for: .touchUpInside)
        view.addSubview(dimming)
        dimming.pinEdges(to: view)

        sheet.backgroundColor = Palette.bgElevated
        sheet.layer.cornerRadius = Metrics.radiusL
        sheet.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        sheet.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(sheet)

        // Grab handle; dragging it (or the strip around it) down closes the sheet, like the panel sheet.
        let grabber = UIView()
        let handle = UIView()
        handle.backgroundColor = Palette.controlOff
        handle.layer.cornerRadius = 2.5
        handle.isUserInteractionEnabled = false
        handle.translatesAutoresizingMaskIntoConstraints = false
        grabber.translatesAutoresizingMaskIntoConstraints = false
        grabber.addSubview(handle)
        grabber.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragged(_:))))
        sheet.addSubview(grabber)

        let scroll = UIScrollView()
        scroll.alwaysBounceVertical = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        sheet.addSubview(scroll)
        stack.axis = .vertical
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)

        let maxWidth = sheet.widthAnchor.constraint(lessThanOrEqualToConstant: 560)
        let fullWidth = sheet.widthAnchor.constraint(equalTo: view.widthAnchor)
        fullWidth.priority = .defaultHigh
        let bottom = sheet.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        let fitHeight = scroll.heightAnchor.constraint(equalTo: stack.heightAnchor)
        fitHeight.priority = UILayoutPriority(UILayoutPriority.defaultHigh.rawValue - 1)
        NSLayoutConstraint.activate([
            maxWidth, fullWidth, bottom,
            sheet.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            sheet.heightAnchor.constraint(lessThanOrEqualTo: view.heightAnchor, multiplier: 0.7),
            grabber.topAnchor.constraint(equalTo: sheet.topAnchor),
            grabber.leadingAnchor.constraint(equalTo: sheet.leadingAnchor),
            grabber.trailingAnchor.constraint(equalTo: sheet.trailingAnchor),
            grabber.heightAnchor.constraint(equalToConstant: 16),
            handle.centerXAnchor.constraint(equalTo: grabber.centerXAnchor),
            handle.topAnchor.constraint(equalTo: grabber.topAnchor, constant: 7),
            handle.widthAnchor.constraint(equalToConstant: 36),
            handle.heightAnchor.constraint(equalToConstant: 5),
            scroll.topAnchor.constraint(equalTo: grabber.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: sheet.leadingAnchor, constant: 10),
            scroll.trailingAnchor.constraint(equalTo: sheet.trailingAnchor, constant: -10),
            scroll.bottomAnchor.constraint(equalTo: sheet.safeAreaLayoutGuide.bottomAnchor, constant: -10),
            fitHeight,
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
        ])
        build()
        view.accessibilityViewIsModal = true
        // Off screen (or transparent with Reduce Motion) until viewDidAppear animates it in.
        if UIAccessibility.isReduceMotionEnabled {
            sheet.alpha = 0
        } else {
            sheet.transform = CGAffineTransform(translationX: 0, y: UIScreen.main.bounds.height)
        }
    }

    /// The sheet slides up (fades with Reduce Motion) while the backdrop fades in, same duration and curve.
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        view.layoutIfNeeded()
        UIView.animate(withDuration: SheetViewController.duration, delay: 0, options: [.curveEaseOut]) {
            self.sheet.transform = .identity
            self.sheet.alpha = 1
            self.dimming.alpha = 1
        }
        UIAccessibility.post(notification: .screenChanged, argument: stack.arrangedSubviews.first)
    }

    override func accessibilityPerformEscape() -> Bool {
        close()
        return true
    }

    /// The sheet follows the finger down, the backdrop fades with it; far or fast enough closes it.
    @objc private func dragged(_ pan: UIPanGestureRecognizer) {
        guard !closing else { return }
        let distance = max(0, pan.translation(in: view).y)
        let height = max(1, sheet.bounds.height)
        switch pan.state {
        case .changed:
            sheet.transform = CGAffineTransform(translationX: 0, y: distance)
            dimming.alpha = 1 - min(1, distance / height)
            let past = distance > height * 0.25
            if past && !pastDismissPoint { Haptics.tick() }
            pastDismissPoint = past
        case .ended, .cancelled:
            pastDismissPoint = false
            if pan.state == .ended && (distance > height * 0.25 || pan.velocity(in: view).y > 700) {
                close()
            } else {
                UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                    self.sheet.transform = .identity
                    self.dimming.alpha = 1
                }
            }
        default:
            break
        }
    }

    private var closing = false

    func close(then completion: (() -> Void)? = nil) {
        guard !closing else { return }
        closing = true
        let fade = UIAccessibility.isReduceMotionEnabled
        UIView.animate(withDuration: SheetViewController.duration, delay: 0, options: [.curveEaseOut, .beginFromCurrentState], animations: {
            if fade {
                self.sheet.alpha = 0
            } else {
                self.sheet.transform = CGAffineTransform(translationX: 0, y: self.sheet.bounds.height)
            }
            self.dimming.alpha = 0
        }, completion: { _ in
            self.dismiss(animated: false) {
                self.onClose?()
                completion?()
            }
        })
    }

    private func build() {
        if let title = titleText {
            stack.addArrangedSubview(headerLabel(title))
        }
        for item in items {
            switch item {
            case let .header(text):
                stack.addArrangedSubview(headerLabel(text))
            case .separator:
                let line = UIView()
                line.backgroundColor = Palette.border
                line.translatesAutoresizingMaskIntoConstraints = false
                line.heightAnchor.constraint(equalToConstant: 1).isActive = true
                let wrapper = UIView()
                wrapper.addSubview(line)
                line.pinEdges(to: wrapper, insets: UIEdgeInsets(top: 6, left: 4, bottom: 6, right: 4))
                stack.addArrangedSubview(wrapper)
            case let .note(text):
                let label = UILabel.make(text, font: Fonts.small, color: Palette.textMuted, lines: 0)
                let wrapper = UIView()
                wrapper.addSubview(label)
                label.pinEdges(to: wrapper, insets: UIEdgeInsets(top: 6, left: 10, bottom: 6, right: 10))
                stack.addArrangedSubview(wrapper)
            case let .info(text, detail, icon, identifier):
                let row = SheetRow(action: SheetAction(text, detail: detail, icon: icon, identifier: identifier, handler: {})) { _ in }
                row.isUserInteractionEnabled = false
                row.accessibilityTraits = .staticText
                stack.addArrangedSubview(row)
            case let .action(action):
                stack.addArrangedSubview(SheetRow(action: action) { [weak self] row in
                    guard action.enabled else { return }
                    if action.keepOpen {
                        action.handler()
                        if let checked = row.action.checked {
                            row.setChecked(!checked)
                        }
                    } else {
                        self?.close(then: action.handler)
                    }
                })
            case let .custom(view):
                stack.addArrangedSubview(view)
            }
        }
    }

    private func headerLabel(_ text: String) -> UIView {
        let label = UILabel.make(text.uppercased(), font: Fonts.sectionHeader, color: Palette.textMuted)
        label.accessibilityTraits = .header
        label.accessibilityLabel = text
        let wrapper = UIView()
        wrapper.addSubview(label)
        label.pinEdges(to: wrapper, insets: UIEdgeInsets(top: 8, left: 10, bottom: 4, right: 10))
        return wrapper
    }
}

/// One menu row: icon, title + description, check mark.
final class SheetRow: UIControl {
    private(set) var action: SheetAction
    let titleLabel = UILabel.make(nil, font: Fonts.body(15))
    let detailLabel = UILabel.make(nil, font: Fonts.help, color: Palette.textMuted, lines: 0)
    private let checkView = UIImageView(image: Icon.check()?.withRenderingMode(.alwaysTemplate))
    private let tap: (SheetRow) -> Void

    init(action: SheetAction, tap: @escaping (SheetRow) -> Void) {
        self.action = action
        self.tap = tap
        super.init(frame: .zero)
        layer.cornerRadius = Metrics.radiusS
        let iconView = UIImageView(image: action.icon?.withRenderingMode(.alwaysTemplate))
        iconView.tintColor = action.destructive ? Palette.danger : Palette.textMuted
        iconView.contentMode = .center
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 20).isActive = true
        titleLabel.text = action.title
        titleLabel.numberOfLines = 0
        titleLabel.textColor = action.destructive ? Palette.danger : Palette.text
        detailLabel.text = action.detail
        detailLabel.isHidden = action.detail == nil
        let labels = UIStackView(arrangedSubviews: [titleLabel, detailLabel])
        labels.axis = .vertical
        labels.spacing = 2
        checkView.tintColor = Palette.accent
        checkView.contentMode = .center
        checkView.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [iconView, labels, checkView])
        row.spacing = 10
        row.alignment = .center
        row.isUserInteractionEnabled = false
        addSubview(row)
        row.pinEdges(to: self, insets: UIEdgeInsets(top: 12, left: 10, bottom: 12, right: 10))
        iconView.isHidden = action.icon == nil
        isEnabled = action.enabled
        alpha = action.enabled ? 1 : 0.5
        isAccessibilityElement = true
        accessibilityIdentifier = action.identifier
        accessibilityTraits = action.enabled ? .button : [.button, .notEnabled]
        setChecked(action.checked)
        addAction(UIAction { [weak self] _ in
            guard let self = self else { return }
            self.tap(self)
        }, for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let titleWidth = titleLabel.bounds.width
        let detailWidth = detailLabel.bounds.width
        guard titleLabel.preferredMaxLayoutWidth != titleWidth || detailLabel.preferredMaxLayoutWidth != detailWidth else { return }
        titleLabel.preferredMaxLayoutWidth = titleWidth
        detailLabel.preferredMaxLayoutWidth = detailWidth
        superview?.setNeedsLayout()
    }

    override var isHighlighted: Bool { didSet { backgroundColor = isHighlighted ? Palette.surfaceHover : .clear } }

    func setChecked(_ checked: Bool?) {
        action.checked = checked
        checkView.isHidden = checked != true
        let detail = action.detail.map { ", \($0)" } ?? ""
        accessibilityLabel = action.title + detail
        if checked == true {
            accessibilityTraits.insert(.selected)
        } else {
            accessibilityTraits.remove(.selected)
        }
    }

    /// Live label updates (mic test countdown, "Playing").
    func setTitle(_ title: String, enabled: Bool) {
        titleLabel.text = title
        accessibilityLabel = title + (action.detail.map { ", \($0)" } ?? "")
        isEnabled = enabled
        alpha = enabled ? 1 : 0.5
        action.enabled = enabled
        accessibilityTraits = enabled ? accessibilityTraits.subtracting(.notEnabled) : accessibilityTraits.union(.notEnabled)
    }
}

struct DialogButton {
    let title: String
    let style: ButtonStyle
    var identifier: String?
    /// nil just closes the dialog.
    var handler: (() -> Void)?
}

/// Centred dialog card: title, body, optional content, buttons. Confirm buttons close the
/// dialog first, then run.
final class DialogViewController: UIViewController {
    private let titleText: String
    private let bodyText: String?
    private let content: UIView?
    private let buttons: [DialogButton]
    private var buttonViews: [UIView] = []
    private let column = UIStackView()
    private let buttonRow = UIStackView()
    private var stackedButtons: Bool?

    init(title: String, body: String?, content: UIView? = nil, buttons: [DialogButton]) {
        self.titleText = title
        self.bodyText = body
        self.content = content
        self.buttons = buttons
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Palette.mediaScrim
        let card = CardView()
        card.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(card)
        let width = card.widthAnchor.constraint(equalToConstant: 420)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 16),
            card.topAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.topAnchor, constant: 24),
            width,
        ])
        let title = UILabel.make(titleText, font: Fonts.dialogTitle, lines: 0)
        title.accessibilityTraits = .header
        column.addArrangedSubview(title)
        column.axis = .vertical
        column.spacing = Metrics.space3
        if let body = bodyText {
            column.addArrangedSubview(UILabel.make(body, font: Fonts.body(), color: Palette.textMuted, lines: 0))
        }
        if let content = content {
            column.addArrangedSubview(content)
        }
        buttonViews = buttons.map { spec in
            let button = DemoButton(spec.title, style: spec.style)
            button.accessibilityIdentifier = spec.identifier
            button.addAction(UIAction { [weak self, weak button] _ in
                button?.isEnabled = false
                self?.dismiss(animated: true) { spec.handler?() }
            }, for: .touchUpInside)
            return button
        }
        buttonRow.spacing = Metrics.space2
        layoutButtons()
        column.setCustomSpacing(Metrics.space5, after: column.arrangedSubviews.last ?? title)
        column.addArrangedSubview(buttonRow)
        // As tall as the content, up to the safe area less 48 pt; taller content scrolls (landscape,
        // large text).
        let scroll = UIScrollView()
        card.addSubview(scroll)
        scroll.pinEdges(to: card)
        scroll.addSubview(column)
        column.translatesAutoresizingMaskIntoConstraints = false
        let fitContent = scroll.heightAnchor.constraint(equalTo: scroll.contentLayoutGuide.heightAnchor)
        fitContent.priority = UILayoutPriority(UILayoutPriority.defaultHigh.rawValue - 1)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 20),
            column.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -20),
            column.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 24),
            column.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -24),
            scroll.heightAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.heightAnchor, constant: -48),
            fitContent,
        ])
        view.accessibilityViewIsModal = true
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutButtons()
    }

    /// Narrow windows, or titles too wide for one row, stack the buttons, primary first; otherwise they sit
    /// in a row on the right. Follows rotation, iPad window resizes and text size.
    private func layoutButtons() {
        let rowWidth = buttonViews.reduce(0) { $0 + $1.intrinsicContentSize.width }
            + buttonRow.spacing * CGFloat(max(0, buttonViews.count - 1))
        let stacked = (isViewLoaded ? view.bounds.width : UIScreen.main.bounds.width) < 440
            || (column.bounds.width > 0 && rowWidth > column.bounds.width)
        guard stacked != stackedButtons else { return }
        stackedButtons = stacked
        buttonRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let ordered = stacked ? buttonViews.reversed() : buttonViews
        if !stacked {
            buttonRow.addArrangedSubview(UIView())
        }
        ordered.forEach { buttonRow.addArrangedSubview($0) }
        buttonRow.axis = stacked ? .vertical : .horizontal
        buttonRow.alignment = stacked ? .fill : .center
    }

    override func accessibilityPerformEscape() -> Bool {
        dismiss(animated: true)
        return true
    }
}

extension UIViewController {
    /// The controller to present from (a sheet may already be up).
    func topmostPresented() -> UIViewController {
        var top: UIViewController = self
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }
}
