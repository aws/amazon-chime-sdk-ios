//
//  StatusScreens.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import UIKit

/// A centred card screen, shared by the end, failure and permission screens.
class CardScreenViewController: UIViewController {
    let card = CardView()
    let column = UIStackView()
    let buttonRow = UIStackView()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Palette.bg
        let scroll = UIScrollView()
        scroll.alwaysBounceVertical = true
        view.addSubview(scroll)
        scroll.pinEdges(to: view.safeAreaLayoutGuide)
        let content = UIView()
        scroll.addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        card.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(card)
        let cardWidth = card.widthAnchor.constraint(equalToConstant: 540)
        cardWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            content.heightAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.heightAnchor),
            card.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: Metrics.space4),
            card.topAnchor.constraint(greaterThanOrEqualTo: content.topAnchor, constant: Metrics.space5),
            cardWidth,
        ])
        column.axis = .vertical
        column.spacing = Metrics.space3
        column.alignment = .fill
        card.addSubview(column)
        column.pinEdges(to: card, insets: UIEdgeInsets(top: 28, left: 24, bottom: 28, right: 24))
        buttonRow.spacing = Metrics.space2
        buttonRow.distribution = .fillEqually
    }

    func addTitle(_ text: String, identifier: String? = nil) {
        let label = UILabel.make(text, font: Fonts.cardTitle, lines: 0, align: .center)
        label.accessibilityTraits = .header
        label.accessibilityIdentifier = identifier
        column.addArrangedSubview(label)
    }

    func addText(_ text: String, color: UIColor = Palette.textMuted, font: UIFont = Fonts.body()) {
        column.addArrangedSubview(UILabel.make(text, font: font, color: color, lines: 0, align: .center))
    }

    private var rowButtons: [DemoButton] = []

    func addButtons(_ buttons: [DemoButton]) {
        rowButtons = buttons
        for button in buttons {
            buttonRow.addArrangedSubview(button)
        }
        column.setCustomSpacing(Metrics.space5, after: column.arrangedSubviews.last ?? column)
        column.addArrangedSubview(buttonRow)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutButtonRow()
    }

    /// Side by side while every title fits at equal widths, else stacked with the primary (last) first.
    private func layoutButtonRow() {
        guard rowButtons.count > 1, column.bounds.width > 0 else { return }
        let widest = rowButtons.map { $0.intrinsicContentSize.width }.max() ?? 0
        let count = CGFloat(rowButtons.count)
        let stacked = widest * count + buttonRow.spacing * (count - 1) > column.bounds.width
        guard stacked != (buttonRow.axis == .vertical) else { return }
        rowButtons.forEach { buttonRow.removeArrangedSubview($0) }
        buttonRow.axis = stacked ? .vertical : .horizontal
        for button in stacked ? rowButtons.reversed() : rowButtons {
            buttonRow.addArrangedSubview(button)
        }
    }
}

/// "You left the meeting" (and the other end titles), "Could not join the meeting", "Unable to join meeting".
final class StatusCardViewController: CardScreenViewController {
    private let titleText: String
    private let meeting: String
    private let bodyText: String?
    private let errorText: String?
    private var pendingButtons: [DemoButton] = []
    var titleIdentifier: String?

    init(title: String, meeting: String, body: String?, error: String?) {
        titleText = title
        self.meeting = meeting
        bodyText = body
        errorText = error
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func addButton(_ title: String, style: ButtonStyle, action: @escaping () -> Void) {
        let button = DemoButton(title, style: style)
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        pendingButtons.append(button)
    }

    func setButtonsEnabled(_ enabled: Bool) {
        pendingButtons.forEach { $0.isEnabled = enabled }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        addTitle(titleText, identifier: titleIdentifier)
        if !meeting.isEmpty {
            addText(Str.meetingLabel(meeting))
        }
        if let body = bodyText {
            addText(body, color: Palette.text)
        }
        if let error = errorText, !error.isEmpty {
            addText(error, color: Palette.danger, font: Fonts.small)
        }
        addButtons(pendingButtons)
    }
}

/// "Allow microphone and camera" while the system asks; "Microphone and camera are blocked" after a denial.
final class PermissionViewController: CardScreenViewController {
    enum Mode { case ask, blocked }
    private let mode: Mode
    private let onContinue: () -> Void

    init(mode: Mode, onContinue: @escaping () -> Void) {
        self.mode = mode
        self.onContinue = onContinue
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        switch mode {
        case .ask:
            addTitle(Str.allowTitle)
            addText(Str.allowBody)
        case .blocked:
            addTitle(Str.blockedTitle)
            addText(Str.blockedBody)
            let without = DemoButton(Str.continueWithout, style: .ghost)
            without.addAction(UIAction { [weak self] _ in self?.onContinue() }, for: .touchUpInside)
            let settings = DemoButton(Str.openSettings, style: .primary)
            settings.addAction(UIAction { _ in Permissions.openAppSettings() }, for: .touchUpInside)
            addButtons([without, settings])
        }
    }
}
