//
//  Sheets.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import UIKit

// Menus are bottom sheets on phones (`.menu-sheet`, spec 6.8); dialogs are centred cards.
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
    case action(SheetAction)
    /// Emoji grid (React menu): emoji, accessibility name, handler.
    case emojiRow([(String, String, () -> Void)])
    case custom(UIView)
}

final class SheetViewController: UIViewController {
    private let titleText: String?
    private let items: [SheetItem]
    private let dimming = UIControl()
    private let sheet = UIView()
    private let stack = UIStackView()
    private var sheetBottom: NSLayoutConstraint?
    var onClose: (() -> Void)?

    init(title: String?, items: [SheetItem]) {
        self.titleText = title
        self.items = items
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    static func present(from presenter: UIViewController, title: String?, items: [SheetItem],
                        onClose: (() -> Void)? = nil) {
        let sheet = SheetViewController(title: title, items: items)
        sheet.onClose = onClose
        presenter.topmostPresented().present(sheet, animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        dimming.backgroundColor = Palette.mediaScrim
        dimming.addAction(UIAction { [weak self] _ in self?.close() }, for: .touchUpInside)
        view.addSubview(dimming)
        dimming.pinEdges(to: view)

        sheet.backgroundColor = Palette.bgElevated
        sheet.layer.cornerRadius = Metrics.radiusL
        sheet.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        sheet.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(sheet)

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
        let bottom = sheet.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: 600)
        sheetBottom = bottom
        let fitHeight = scroll.heightAnchor.constraint(equalTo: stack.heightAnchor)
        fitHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([
            maxWidth, fullWidth, bottom,
            sheet.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            sheet.heightAnchor.constraint(lessThanOrEqualTo: view.heightAnchor, multiplier: 0.7),
            scroll.topAnchor.constraint(equalTo: sheet.topAnchor, constant: 10),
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
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        view.layoutIfNeeded()
        sheetBottom?.constant = 0
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.2) { self.view.layoutIfNeeded() }
        UIAccessibility.post(notification: .screenChanged, argument: stack.arrangedSubviews.first)
    }

    override func accessibilityPerformEscape() -> Bool {
        close()
        return true
    }

    private var closing = false

    func close(then completion: (() -> Void)? = nil) {
        guard !closing else { return }
        closing = true
        sheetBottom?.constant = sheet.bounds.height + 40
        UIView.animate(withDuration: 0.15, animations: { self.view.layoutIfNeeded() }, completion: { _ in
            self.dismiss(animated: true) {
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
            case let .emojiRow(emoji):
                let row = UIStackView()
                row.distribution = .fillEqually
                row.spacing = 4
                for (glyph, name, handler) in emoji {
                    let button = UIButton(type: .system)
                    button.setTitle(glyph, for: .normal)
                    button.titleLabel?.font = Fonts.body(24)
                    button.accessibilityLabel = name
                    button.layer.cornerRadius = Metrics.radiusS
                    button.heightAnchor.constraint(equalToConstant: 48).isActive = true
                    button.addAction(UIAction { [weak self] _ in self?.close(then: handler) }, for: .touchUpInside)
                    row.addArrangedSubview(button)
                }
                stack.addArrangedSubview(row)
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

/// One `.menu-item`: icon, title + description, check mark.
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

    override var isHighlighted: Bool { didSet { backgroundColor = isHighlighted ? Palette.surfaceHover : .clear } }

    func setChecked(_ checked: Bool?) {
        action.checked = checked
        checkView.isHidden = checked != true
        let detail = action.detail.map { ", \($0)" } ?? ""
        accessibilityLabel = action.title + detail
        if let checked = checked {
            accessibilityValue = checked ? "checked" : "not checked"
        }
    }

    /// Live label updates (mic test countdown, "Playing").
    func setTitle(_ title: String, enabled: Bool) {
        titleLabel.text = title
        accessibilityLabel = title
        isEnabled = enabled
        alpha = enabled ? 1 : 0.5
        action.enabled = enabled
    }
}

struct DialogButton {
    let title: String
    let style: ButtonStyle
    var identifier: String?
    /// nil just closes the dialog.
    var handler: (() -> Void)?
}

/// Centred `dialog.dialog` card: title, body, optional content, buttons. Confirm buttons close the
/// dialog first, then run.
final class DialogViewController: UIViewController {
    private let titleText: String
    private let bodyText: String?
    private let content: UIView?
    private let buttons: [DialogButton]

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
        let column = UIStackView(arrangedSubviews: [title])
        column.axis = .vertical
        column.spacing = Metrics.space3
        if let body = bodyText {
            column.addArrangedSubview(UILabel.make(body, font: Fonts.body(), color: Palette.textMuted, lines: 0))
        }
        if let content = content {
            column.addArrangedSubview(content)
        }
        let buttonViews: [UIView] = buttons.map { spec in
            let button = DemoButton(spec.title, style: spec.style)
            button.accessibilityIdentifier = spec.identifier
            button.addAction(UIAction { [weak self, weak button] _ in
                button?.isEnabled = false
                self?.dismiss(animated: true) { spec.handler?() }
            }, for: .touchUpInside)
            return button
        }
        let compact = UIScreen.main.bounds.width < 440
        let row = UIStackView(arrangedSubviews: compact ? buttonViews.reversed() : buttonViews)
        row.axis = compact ? .vertical : .horizontal
        row.spacing = Metrics.space2
        row.alignment = compact ? .fill : .center
        if !compact {
            row.insertArrangedSubview(UIView(), at: 0)
        }
        column.setCustomSpacing(Metrics.space5, after: column.arrangedSubviews.last ?? title)
        column.addArrangedSubview(row)
        card.addSubview(column)
        column.pinEdges(to: card, insets: UIEdgeInsets(top: 20, left: 24, bottom: 20, right: 24))
        view.accessibilityViewIsModal = true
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
