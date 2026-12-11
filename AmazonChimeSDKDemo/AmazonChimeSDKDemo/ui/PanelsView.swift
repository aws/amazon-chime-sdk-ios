//
//  PanelsView.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import AmazonChimeSDK
import UIKit

// Panels. Phones: one panel at a time in a bottom sheet over the lower two thirds, above
// the dock. Tablets: a side panel where People, Chat and Transcript stack (equal heights) and Media
// metrics takes the panel alone.

enum PanelKind: CaseIterable {
    case people, chat, transcript, metrics
}

final class PanelHost: UIView {
    /// Bottom sheet (phone layout) or side panel; the owner switches it when the layout changes.
    private(set) var isSheet = false
    private let stack = UIStackView()
    private let grabber = UIView()
    private var grabberHeight: NSLayoutConstraint?
    private var headerDrags: [UIPanGestureRecognizer] = []
    private(set) var open: [PanelKind] = []
    private var sections: [PanelKind: PanelSection] = [:]
    private var onScreen = false
    private var pastDismissPoint = false
    var onChange: (() -> Void)?
    /// After the panel is gone from the screen, with the panels that were open: VoiceOver focus goes
    /// back to the control that opened them.
    var onClosed: (([PanelKind]) -> Void)?
    private var closing: [PanelKind] = []
    /// Phones: dims the screen behind the sheet and closes it on a tap. The owner adds it right under
    /// the sheet and under the dock; it fades with the sheet's slide.
    let backdrop = UIControl()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Palette.bgElevated
        layer.borderWidth = 1
        layer.borderColor = Palette.border.resolvedColor(with: traitCollection).cgColor
        layer.cornerRadius = Metrics.radiusL
        stack.axis = .vertical
        stack.distribution = .fillEqually
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let handle = UIView()
        handle.backgroundColor = Palette.controlOff
        handle.layer.cornerRadius = 2.5
        handle.isUserInteractionEnabled = false
        handle.translatesAutoresizingMaskIntoConstraints = false
        grabber.addSubview(handle)
        grabber.clipsToBounds = true
        grabber.translatesAutoresizingMaskIntoConstraints = false
        grabber.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragged(_:))))
        addSubview(grabber)
        let height = grabber.heightAnchor.constraint(equalToConstant: 0)
        grabberHeight = height
        NSLayoutConstraint.activate([
            grabber.topAnchor.constraint(equalTo: topAnchor),
            grabber.leadingAnchor.constraint(equalTo: leadingAnchor),
            grabber.trailingAnchor.constraint(equalTo: trailingAnchor),
            height,
            handle.centerXAnchor.constraint(equalTo: grabber.centerXAnchor),
            handle.topAnchor.constraint(equalTo: grabber.topAnchor, constant: 7),
            handle.widthAnchor.constraint(equalToConstant: 36),
            handle.heightAnchor.constraint(equalToConstant: 5),
            stack.topAnchor.constraint(equalTo: grabber.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        backdrop.backgroundColor = UIColor(white: 0, alpha: 0.32)
        backdrop.alpha = 0
        backdrop.isHidden = true
        backdrop.accessibilityIdentifier = "panelBackdrop"
        backdrop.addAction(UIAction { [weak self] _ in self?.closeAll() }, for: .touchUpInside)
        isHidden = true
        applyStyle()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        layer.borderColor = Palette.border.resolvedColor(with: traitCollection).cgColor
    }

    /// Sheet: one panel, grab handle, swipe down, backdrop, modal for VoiceOver. Side panel: stacked
    /// panels, no handle. Switching keeps what is open (only the last panel when it becomes a sheet).
    func setSheet(_ sheet: Bool) {
        guard sheet != isSheet else { return }
        isSheet = sheet
        applyStyle()
        transform = .identity
        alpha = 1
        backdrop.isHidden = !(sheet && onScreen)
        backdrop.alpha = sheet && onScreen ? 1 : 0
        if sheet, open.count > 1, let last = open.last {
            open = [last]
            render()
        }
    }

    private func applyStyle() {
        layer.maskedCorners = isSheet ? [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            : [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        grabberHeight?.constant = isSheet ? 16 : 0
        grabber.isHidden = !isSheet
        headerDrags.forEach { $0.isEnabled = isSheet }
        accessibilityIdentifier = isSheet ? "panelSheet" : "panelSide"
        accessibilityViewIsModal = isSheet
    }

    func register(_ kind: PanelKind, _ section: PanelSection) {
        sections[kind] = section
        section.onClose = { [weak self] in self?.toggle(kind) }
        let drag = UIPanGestureRecognizer(target: self, action: #selector(dragged(_:)))
        drag.isEnabled = isSheet
        section.header.addGestureRecognizer(drag)
        headerDrags.append(drag)
    }

    func isOpen(_ kind: PanelKind) -> Bool { open.contains(kind) }

    /// The sheet switches to the tapped panel; the side panel stacks them, Media metrics alone.
    func toggle(_ kind: PanelKind) {
        if let index = open.firstIndex(of: kind) {
            open.remove(at: index)
            justOpened = nil
        } else if kind == .metrics || isSheet {
            open = [kind]
            justOpened = kind
        } else {
            open.removeAll { $0 == .metrics }
            open.append(kind)
            justOpened = kind
        }
        render()
    }

    /// VoiceOver moves into the panel just opened, else the first one.
    private var justOpened: PanelKind?

    func close(_ kind: PanelKind) {
        if isOpen(kind) { toggle(kind) }
    }

    func closeAll() {
        guard !open.isEmpty else { return }
        open = []
        render()
    }

    override func accessibilityPerformEscape() -> Bool {
        guard !open.isEmpty else { return false }
        closeAll()
        return true
    }

    private func render() {
        if open.isEmpty && onScreen {
            closing = PanelKind.allCases.filter { kind in stack.arrangedSubviews.contains { $0 === sections[kind] } }
        }
        if !open.isEmpty {
            // Panels that stay open keep their content and scroll position.
            let shown = Set(stack.arrangedSubviews.map { ObjectIdentifier($0) })
            stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            for kind in PanelKind.allCases where open.contains(kind) {
                if let section = sections[kind] {
                    section.divider.isHidden = stack.arrangedSubviews.isEmpty
                    stack.addArrangedSubview(section)
                    if !shown.contains(ObjectIdentifier(section)) { section.didOpen() }
                }
            }
        }
        if !open.isEmpty && !onScreen {
            onScreen = true
            present()
        } else if open.isEmpty && onScreen {
            onScreen = false
            dismissSheet()
        }
        onChange?()
        if !open.isEmpty {
            let target = justOpened.flatMap { sections[$0] } ?? stack.arrangedSubviews.first
            UIAccessibility.post(notification: .screenChanged, argument: target)
        }
    }

    // MARK: Sheet motion: 250 ms ease-out up and down (a fade with Reduce Motion); the backdrop fades
    // in the same animation.

    private static let duration: TimeInterval = 0.25

    private func present() {
        isHidden = false
        guard isSheet else { return }
        superview?.layoutIfNeeded()
        backdrop.isHidden = false
        if UIAccessibility.isReduceMotionEnabled {
            transform = .identity
            alpha = 0
        } else {
            alpha = 1
            transform = CGAffineTransform(translationX: 0, y: bounds.height)
        }
        UIView.animate(withDuration: PanelHost.duration, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
            self.transform = .identity
            self.alpha = 1
            self.backdrop.alpha = 1
        }
    }

    private func dismissSheet() {
        guard isSheet else {
            finishClosing()
            return
        }
        let fade = UIAccessibility.isReduceMotionEnabled
        UIView.animate(withDuration: PanelHost.duration, delay: 0, options: [.curveEaseOut, .beginFromCurrentState], animations: {
            if fade {
                self.alpha = 0
            } else {
                self.transform = CGAffineTransform(translationX: 0, y: self.bounds.height)
            }
            self.backdrop.alpha = 0
        }, completion: { _ in
            if !self.onScreen { self.finishClosing() }
        })
    }

    private func finishClosing() {
        isHidden = true
        backdrop.isHidden = true
        transform = .identity
        alpha = 1
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let closed = closing
        closing = []
        onClosed?(closed)
    }

    /// Swiping the handle or a header down drags the sheet; far or fast enough closes it.
    @objc private func dragged(_ pan: UIPanGestureRecognizer) {
        guard isSheet, onScreen else { return }
        let distance = max(0, pan.translation(in: superview).y)
        switch pan.state {
        case .changed:
            transform = CGAffineTransform(translationX: 0, y: distance)
            backdrop.alpha = 1 - min(1, distance / max(1, bounds.height))
            let past = distance > bounds.height * 0.25
            if past && !pastDismissPoint { Haptics.tick() }
            pastDismissPoint = past
        case .ended, .cancelled:
            pastDismissPoint = false
            let fling = pan.velocity(in: superview).y > 700
            if pan.state == .ended && (distance > bounds.height * 0.25 || fling) {
                closeAll()
            } else {
                UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                    self.transform = .identity
                    self.backdrop.alpha = 1
                }
            }
        default:
            break
        }
    }
}

/// A panel section: header (title, badges, close X) over its content.
class PanelSection: UIView {
    let titleLabel = UILabel.make(nil, font: Fonts.body(14, .semibold))
    let header = UIStackView()
    let content = UIView()
    /// The line between stacked side-panel sections.
    let divider = UIView()
    var onClose: (() -> Void)?

    init(title: String, closeLabel: String) {
        super.init(frame: .zero)
        titleLabel.text = title
        titleLabel.accessibilityTraits = .header
        let close = IconButton(Icon.close(14), label: closeLabel, size: 34, tint: Palette.textMuted)
        close.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .touchUpInside)
        header.addArrangedSubview(titleLabel)
        header.spacing = Metrics.space2
        header.alignment = .center
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        header.addArrangedSubview(spacer)
        header.addArrangedSubview(close)
        header.translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        divider.backgroundColor = Palette.border
        divider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(divider)
        addSubview(header)
        addSubview(content)
        // Three stacked iPad panels with the keyboard up may not have 120 pt each; they shrink instead.
        let minimumHeight = heightAnchor.constraint(greaterThanOrEqualToConstant: 120)
        minimumHeight.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            divider.topAnchor.constraint(equalTo: topAnchor),
            divider.leadingAnchor.constraint(equalTo: leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: trailingAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1),
            header.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            content.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 4),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
            minimumHeight,
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func didOpen() {}
}

// MARK: People

final class PeoplePanel: PanelSection {
    private weak var model: MeetingModel?
    private let countBadge = BadgeLabel()
    private let handBadge = UILabel.make(nil, font: Fonts.fixed(11, .semibold), color: Palette.text)
    private let scroll = UIScrollView()
    private let list = UIStackView()
    private var rows: [String: PeopleRow] = [:]

    init(model: MeetingModel) {
        self.model = model
        super.init(title: Str.people, closeLabel: Str.closePeople)
        header.insertArrangedSubview(countBadge, at: 1)
        handBadge.backgroundColor = Palette.warningTintStrong
        handBadge.layer.cornerRadius = 9
        handBadge.layer.masksToBounds = true
        handBadge.textAlignment = .center
        handBadge.isHidden = true
        handBadge.heightAnchor.constraint(equalToConstant: 18).isActive = true
        handBadge.widthAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
        header.insertArrangedSubview(handBadge, at: 2)
        list.axis = .vertical
        content.addSubview(scroll)
        scroll.pinEdges(to: content)
        scroll.addSubview(list)
        list.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            list.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            list.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            list.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 6),
            list.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -6),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func didOpen() { reload() }

    /// Membership or order changed (join, leave, hands).
    func reload() {
        guard let model = model else { return }
        let entries = model.sortedRoster
        let ids = Set(entries.map { $0.attendeeId })
        for (id, row) in rows where !ids.contains(id) {
            row.removeFromSuperview()
            rows.removeValue(forKey: id)
        }
        list.arrangedSubviews.forEach { list.removeArrangedSubview($0) }
        for entry in entries {
            let row = rows[entry.attendeeId] ?? PeopleRow()
            rows[entry.attendeeId] = row
            list.addArrangedSubview(row)
        }
        countBadge.setCount(model.peopleCount)
        let hands = model.raisedHandCount
        handBadge.text = hands > 0 ? "✋ \(hands)" : nil
        handBadge.accessibilityLabel = Str.handsRaised(hands)
        handBadge.isHidden = hands == 0
        refresh()
    }

    /// Levels, mute, signal and speaking only.
    func refresh() {
        guard let model = model else { return }
        for entry in model.sortedRoster {
            rows[entry.attendeeId]?.configure(entry: entry, isSelf: model.isSelf(entry.attendeeId),
                                              speaking: model.speaking.contains(entry.attendeeId))
        }
    }
}

final class PeopleRow: UIView {
    private let avatar = UILabel.make(nil, font: Fonts.fixed(12, .bold), color: .white, align: .center)
    private let name = UILabel.make(nil, font: Fonts.body(14))
    private let hand = UIImageView(image: Icon.hand(16)?.withRenderingMode(.alwaysTemplate))
    private let signal = UIImageView()
    private let mutedIcon = UIImageView(image: Icon.micOff(16)?.withRenderingMode(.alwaysTemplate))
    private let level = MicLevelIcon(size: 16)

    init() {
        super.init(frame: .zero)
        avatar.layer.cornerRadius = 15
        avatar.layer.masksToBounds = true
        avatar.translatesAutoresizingMaskIntoConstraints = false
        avatar.widthAnchor.constraint(equalToConstant: 30).isActive = true
        avatar.heightAnchor.constraint(equalToConstant: 30).isActive = true
        name.lineBreakMode = .byTruncatingTail
        hand.tintColor = Palette.warning
        hand.accessibilityLabel = Str.handRaised
        mutedIcon.tintColor = Palette.danger
        for icon in [signal, mutedIcon] {
            icon.contentMode = .center
            icon.translatesAutoresizingMaskIntoConstraints = false
            icon.widthAnchor.constraint(equalToConstant: 20).isActive = true
        }
        let row = UIStackView(arrangedSubviews: [avatar, name, hand, signal, mutedIcon, level])
        row.spacing = 10
        row.alignment = .center
        name.setContentHuggingPriority(.defaultLow, for: .horizontal)
        addSubview(row)
        row.pinEdges(to: self, insets: UIEdgeInsets(top: 8, left: 10, bottom: 8, right: 10))
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Signal (lost or weak) and mute show side by side; the live level replaces the mute icon.
    func configure(entry: RosterEntry, isSelf: Bool, speaking: Bool) {
        let suffix = entry.isContent ? Str.contentSuffix : (isSelf ? Str.youSuffix : "")
        name.text = entry.name + suffix
        avatar.text = AttendeeLook.initials(entry.name)
        avatar.backgroundColor = Palette.avatar(hue: AttendeeLook.hue(AttendeeLook.baseAttendeeId(entry.attendeeId)))
        avatar.layer.borderWidth = speaking ? 2 : 0
        avatar.layer.borderColor = Palette.success.cgColor
        hand.isHidden = !entry.handRaised
        var signalText = ""
        signal.isHidden = entry.isContent || entry.signal == .high
        if !signal.isHidden {
            let lost = entry.signal == .none
            signal.image = (lost ? Icon.wifiOff(16) : Icon.wifiLow(16))?.withRenderingMode(.alwaysTemplate)
            signal.tintColor = lost ? Palette.danger : Palette.warning
            signalText = lost ? Str.connectionLost : Str.weakConnectionShort
        }
        var micText = ""
        mutedIcon.isHidden = entry.isContent || !entry.muted
        level.isHidden = entry.isContent || entry.muted
        if entry.muted && !entry.isContent {
            micText = Str.muted
        } else if !entry.isContent {
            level.setLevel(entry.level)
            level.outlineTint = speaking ? Palette.success : Palette.textMuted
            micText = speaking ? Str.speaking : Str.microphoneOn
        }
        accessibilityLabel = [name.text ?? "", entry.handRaised ? Str.handRaised : "", signalText, micText]
            .filter { !$0.isEmpty }.joined(separator: ", ")
        // Identifiers UI tests look for: "<name> Muted", "<name> Speaking" or "<name> Not Speaking".
        accessibilityIdentifier = entry.muted ? "\(entry.name) Muted" : (speaking ? "\(entry.name) Speaking" : "\(entry.name) Not Speaking")
    }
}

// MARK: Chat

final class ChatPanel: PanelSection, UITextViewDelegate {
    private weak var model: MeetingModel?
    private let scroll = UIScrollView()
    private let list = UIStackView()
    private let composer = UITextView()
    private let placeholder = UILabel.make(Str.messageEveryone, font: Fonts.body(16), color: Palette.textMuted)
    private let sendButton = IconButton(Icon.send(), label: Str.send, size: 40, tint: Palette.accent)
    private let newMessages = DemoButton(Str.newMessages, style: .primary, small: true, icon: Icon.chevronDown(12))
    private let emptyLabel = UILabel.make(Str.chatEmpty, font: Fonts.small, color: Palette.textMuted, lines: 0, align: .center)
    private let reactionScroll = UIScrollView()
    private var reactionButtons: [UIButton] = []
    private let handToggle = UIButton(type: .custom)
    private var composerHeight: NSLayoutConstraint?
    private var rendered = 0
    private var lastSender: String?
    private var lastGroup: UIStackView?
    private let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter
    }()

    init(model: MeetingModel) {
        self.model = model
        super.init(title: Str.chat, closeLabel: Str.closeChat)
        list.axis = .vertical
        list.spacing = Metrics.space3
        content.addSubview(scroll)
        scroll.addSubview(list)
        scroll.keyboardDismissMode = .interactive
        let composerBar = UIView()
        let border = UIView()
        border.backgroundColor = Palette.border
        composer.font = Fonts.body(16)
        composer.adjustsFontForContentSizeCategory = true
        composer.textColor = Palette.text
        composer.backgroundColor = Palette.surface
        composer.layer.cornerRadius = Metrics.radiusS
        composer.layer.borderWidth = 1
        composer.layer.borderColor = Palette.border.resolvedColor(with: traitCollection).cgColor
        composer.returnKeyType = .send
        composer.delegate = self
        composer.accessibilityLabel = Str.messageEveryone
        composer.accessibilityIdentifier = "Enter message"
        composer.isScrollEnabled = false
        sendButton.accessibilityIdentifier = "Send Message"
        sendButton.addAction(UIAction { [weak self] _ in self?.send() }, for: .touchUpInside)
        newMessages.isHidden = true
        newMessages.layer.cornerRadius = 14
        newMessages.addAction(UIAction { [weak self] _ in self?.scrollToBottom(animated: true) }, for: .touchUpInside)
        for view in [scroll, composerBar, border, composer, placeholder, sendButton, newMessages, emptyLabel] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        content.addSubview(emptyLabel)
        content.addSubview(composerBar)
        composerBar.addSubview(border)
        composerBar.addSubview(composer)
        composerBar.addSubview(placeholder)
        composerBar.addSubview(sendButton)
        content.addSubview(newMessages)
        buildReactionBar(in: composerBar)
        list.translatesAutoresizingMaskIntoConstraints = false
        let height = composer.heightAnchor.constraint(equalToConstant: 40)
        composerHeight = height
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: content.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: composerBar.topAnchor),
            list.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 8),
            list.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -8),
            list.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 12),
            list.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -12),
            composerBar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            composerBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            composerBar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            border.topAnchor.constraint(equalTo: composerBar.topAnchor),
            border.leadingAnchor.constraint(equalTo: composerBar.leadingAnchor),
            border.trailingAnchor.constraint(equalTo: composerBar.trailingAnchor),
            border.heightAnchor.constraint(equalToConstant: 1),
            reactionScroll.topAnchor.constraint(equalTo: composerBar.topAnchor, constant: 6),
            reactionScroll.leadingAnchor.constraint(equalTo: composerBar.leadingAnchor),
            reactionScroll.trailingAnchor.constraint(equalTo: composerBar.trailingAnchor),
            reactionScroll.heightAnchor.constraint(equalToConstant: 44),
            composer.topAnchor.constraint(equalTo: reactionScroll.bottomAnchor, constant: 4),
            composer.bottomAnchor.constraint(equalTo: composerBar.bottomAnchor, constant: -8),
            composer.leadingAnchor.constraint(equalTo: composerBar.leadingAnchor, constant: 8),
            composer.trailingAnchor.constraint(equalTo: sendButton.leadingAnchor, constant: -4),
            height,
            placeholder.leadingAnchor.constraint(equalTo: composer.leadingAnchor, constant: 6),
            placeholder.centerYAnchor.constraint(equalTo: composer.centerYAnchor),
            sendButton.trailingAnchor.constraint(equalTo: composerBar.trailingAnchor, constant: -8),
            sendButton.bottomAnchor.constraint(equalTo: composer.bottomAnchor),
            newMessages.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            newMessages.bottomAnchor.constraint(equalTo: composerBar.topAnchor, constant: -12),
            emptyLabel.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            emptyLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
        ])
        updateComposer()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        composer.layer.borderColor = Palette.border.resolvedColor(with: traitCollection).cgColor
    }

    /// The keyboard comes up only when the composer is tapped.
    override func didOpen() {
        reload()
        updateComposer()
    }

    /// The reactions (`ReactionEmoji.all`) and the raise / lower hand
    /// toggle, seven 44 pt buttons right above the composer; scrolls sideways when it does not fit.
    private func buildReactionBar(in bar: UIView) {
        reactionScroll.showsHorizontalScrollIndicator = false
        reactionScroll.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(reactionScroll)
        let row = UIStackView()
        row.spacing = 2
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        reactionScroll.addSubview(row)
        for reaction in ReactionEmoji.all {
            let button = UIButton(type: .system)
            button.setTitle(reaction.emoji, for: .normal)
            button.titleLabel?.font = Fonts.fixed(22)
            button.accessibilityLabel = reaction.name
            button.layer.cornerRadius = Metrics.radiusS
            button.widthAnchor.constraint(equalToConstant: 44).isActive = true
            button.heightAnchor.constraint(equalToConstant: 44).isActive = true
            button.addAction(UIAction { [weak self] _ in
                Haptics.light()
                self?.model?.sendReaction(reaction.emoji)
            }, for: .touchUpInside)
            reactionButtons.append(button)
            row.addArrangedSubview(button)
        }
        handToggle.setImage(Icon.hand(18)?.withRenderingMode(.alwaysTemplate), for: .normal)
        handToggle.layer.cornerRadius = Metrics.radiusS
        handToggle.accessibilityIdentifier = "buttonRaiseHand"
        handToggle.widthAnchor.constraint(equalToConstant: 44).isActive = true
        handToggle.heightAnchor.constraint(equalToConstant: 44).isActive = true
        handToggle.addAction(UIAction { [weak self] _ in
            Haptics.light()
            self?.model?.toggleHand()
            self?.updateComposer()
        }, for: .touchUpInside)
        row.addArrangedSubview(handToggle)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: reactionScroll.contentLayoutGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: reactionScroll.contentLayoutGuide.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: reactionScroll.contentLayoutGuide.leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: reactionScroll.contentLayoutGuide.trailingAnchor, constant: -8),
            row.heightAnchor.constraint(equalTo: reactionScroll.frameLayoutGuide.heightAnchor),
        ])
    }

    /// Composer, Send and the reaction bar; all off for a replica that is not promoted.
    func updateComposer() {
        let demoted = model?.replicaDemoted ?? false
        composer.isEditable = !demoted
        sendButton.isEnabled = !demoted && !(composer.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        placeholder.text = demoted ? Str.replicaCannotSend : Str.messageEveryone
        placeholder.isHidden = !(composer.text ?? "").isEmpty
        for button in reactionButtons + [handToggle] {
            button.isEnabled = !demoted
            button.alpha = demoted ? 0.5 : 1
        }
        let raised = model?.handRaised ?? false
        handToggle.tintColor = raised ? Palette.accent : Palette.text
        handToggle.backgroundColor = raised ? Palette.accentTint : .clear
        handToggle.accessibilityLabel = raised ? Str.lowerHand : Str.raiseHand
        var traits: UIAccessibilityTraits = .button
        if raised { traits.insert(.selected) }
        if demoted { traits.insert(.notEnabled) }
        handToggle.accessibilityTraits = traits
    }

    var isScrolledToBottom: Bool {
        scroll.contentOffset.y + scroll.bounds.height >= scroll.contentSize.height - 24
    }

    /// Appends messages that arrived since the last render, grouped by sender.
    func reload() {
        guard let model = model else { return }
        let nearBottom = isScrolledToBottom
        let messages = model.chat
        emptyLabel.isHidden = !messages.isEmpty
        guard rendered < messages.count else { return }
        var fromOthers = false
        for message in messages[rendered...] {
            append(message)
            fromOthers = fromOthers || !message.isSelf
        }
        rendered = messages.count
        layoutIfNeeded()
        if nearBottom || !fromOthers {
            scrollToBottom(animated: true)
        } else {
            newMessages.isHidden = false
        }
    }

    private func append(_ message: ChatEntry) {
        let time = timeFormatter.string(from: Date(timeIntervalSince1970: Double(message.timestampMs) / 1000))
        if lastSender != message.senderId || lastGroup == nil {
            let group = UIStackView()
            group.axis = .vertical
            group.spacing = 4
            group.alignment = message.isSelf ? .trailing : .leading
            let header = UILabel.make("\(message.senderName) \(time)", font: Fonts.body(11), color: Palette.textMuted)
            group.addArrangedSubview(header)
            list.addArrangedSubview(group)
            lastGroup = group
            lastSender = message.senderId
        }
        let bubble = UITextView()
        bubble.isEditable = false
        bubble.isScrollEnabled = false
        bubble.backgroundColor = message.isSelf ? Palette.accentStrong : Palette.surfaceHover
        bubble.layer.cornerRadius = 12
        bubble.layer.maskedCorners = message.isSelf
            ? [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner]
            : [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        bubble.textContainerInset = UIEdgeInsets(top: 7, left: 6, bottom: 7, right: 6)
        bubble.attributedText = ChatPanel.attributed(message.text, isSelf: message.isSelf)
        bubble.linkTextAttributes = [.foregroundColor: message.isSelf ? UIColor.white : Palette.accent,
                                     .underlineStyle: NSUnderlineStyle.single.rawValue]
        bubble.accessibilityLabel = "\(message.senderName), \(time): \(message.text)"
        bubble.accessibilityIdentifier = message.text
        bubble.translatesAutoresizingMaskIntoConstraints = false
        lastGroup?.addArrangedSubview(bubble)
        bubble.widthAnchor.constraint(lessThanOrEqualTo: list.widthAnchor, multiplier: 0.85).isActive = true
    }

    /// `ChatMarkup` spans as attributed text (code, links, bold, italic).
    static func attributed(_ text: String, isSelf: Bool) -> NSAttributedString {
        let color: UIColor = isSelf ? .white : Palette.text
        let out = NSMutableAttributedString()
        for span in ChatMarkup.parse(text) {
            var font = Fonts.body(14, span.bold ? .semibold : .regular)
            if span.italic { font = Fonts.italic(14) }
            if span.code { font = Fonts.mono(13) }
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            if let link = span.link, let url = URL(string: link) {
                attributes[.link] = url
            }
            out.append(NSAttributedString(string: span.text, attributes: attributes))
        }
        return out
    }

    func scrollToBottom(animated: Bool) {
        newMessages.isHidden = true
        layoutIfNeeded()
        let y = max(0, scroll.contentSize.height - scroll.bounds.height)
        scroll.setContentOffset(CGPoint(x: 0, y: y), animated: animated)
    }

    private func send() {
        guard let text = composer.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        model?.sendChat(text)
        composer.text = ""
        textViewDidChange(composer)
    }

    // MARK: UITextViewDelegate

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        if text == "\n" {
            send()
            return false
        }
        return true
    }

    func textViewDidChange(_ textView: UITextView) {
        let fitting = textView.sizeThatFits(CGSize(width: textView.bounds.width, height: .greatestFiniteMagnitude)).height
        composerHeight?.constant = min(120, max(40, fitting))
        textView.isScrollEnabled = fitting > 120
        updateComposer()
    }
}

// MARK: Transcript

final class TranscriptPanel: PanelSection {
    private weak var model: MeetingModel?
    private let textView = UITextView()
    private let emptyLabel = UILabel.make(Str.transcriptEmpty, font: Fonts.small, color: Palette.textMuted, lines: 0, align: .center)

    init(model: MeetingModel) {
        self.model = model
        super.init(title: Str.transcript, closeLabel: Str.closeTranscript)
        textView.isEditable = false
        textView.backgroundColor = .clear
        textView.textContainerInset = UIEdgeInsets(top: 4, left: 10, bottom: 8, right: 10)
        textView.accessibilityIdentifier = "transcript"
        content.addSubview(textView)
        textView.pinEdges(to: content)
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            emptyLabel.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            emptyLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func didOpen() { reload(scrollToEnd: true) }

    func reload(scrollToEnd: Bool = false) {
        guard let model = model else { return }
        emptyLabel.isHidden = !model.transcript.isEmpty
        let out = NSMutableAttributedString()
        for entry in model.transcript {
            if out.length > 0 { out.append(NSAttributedString(string: "\n")) }
            switch entry {
            case let .status(text):
                out.append(NSAttributedString(string: text, attributes: [.font: Fonts.help, .foregroundColor: Palette.textMuted]))
            case let .line(line):
                out.append(TranscriptPanel.attributed(line, nameColor: Palette.textMuted, textColor: Palette.text, size: 13))
            }
        }
        // Follows the newest line only while the reader is at the end.
        let atEnd = scrollToEnd || textView.contentOffset.y + textView.bounds.height >= textView.contentSize.height - 24
        let offset = textView.contentOffset
        textView.attributedText = out
        if atEnd {
            textView.scrollRangeToVisibleIfPossible(NSRange(location: max(0, out.length - 1), length: 1))
        } else {
            textView.layoutIfNeeded()
            textView.setContentOffset(offset, animated: false)
        }
    }

    /// "<Name>: text"; words under 0.3 confidence underlined in red, identified entities in green.
    static func attributed(_ line: TranscriptLine, nameColor: UIColor, textColor: UIColor, size: CGFloat,
                           language: Bool = false) -> NSAttributedString {
        let out = NSMutableAttributedString()
        if !line.speaker.isEmpty {
            out.append(NSAttributedString(string: line.speaker + ": ",
                                          attributes: [.font: Fonts.body(size, .semibold), .foregroundColor: nameColor]))
        }
        let body = NSMutableAttributedString(string: line.text, attributes: [.font: Fonts.body(size), .foregroundColor: textColor])
        let ns = line.text as NSString
        for word in line.lowConfidenceWords where !word.isEmpty {
            let range = ns.range(of: word)
            if range.location != NSNotFound {
                body.addAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue,
                                    .underlineColor: Palette.danger], range: range)
            }
        }
        for word in line.entityWords where !word.isEmpty {
            let range = ns.range(of: word)
            if range.location != NSNotFound {
                body.addAttributes([.foregroundColor: Palette.success, .font: Fonts.body(size, .semibold)], range: range)
            }
        }
        out.append(body)
        if language, let code = line.language {
            out.append(NSAttributedString(string: " \(code)", attributes: [.font: Fonts.body(size * 0.8),
                                                                          .foregroundColor: textColor.withAlphaComponent(0.7)]))
        }
        return out
    }
}

// MARK: Media metrics (developer mode)

/// One chart: series are (legend label, SDK `ObservableMetric` name); `scale` converts the SDK unit
/// (bps to kbps); the axis maximum never drops below `floor`.
struct ChartSpec {
    let title: String
    let unit: String
    let series: [(label: String, metric: String)]
    let floor: Double
    var scale: Double = 1
    /// Shown only once one of its metrics had a sample.
    var needsData = false
}

enum MetricsTab: Int, CaseIterable {
    case network, audio, video

    var title: String {
        switch self {
        case .network: return Str.metricsNetwork
        case .audio: return Str.metricsAudio
        case .video: return Str.metricsVideo
        }
    }

    var charts: [ChartSpec] {
        switch self {
        case .network:
            return [
                ChartSpec(title: Str.chartBandwidth, unit: Str.unitKbps,
                          series: [(Str.seriesSend, "videoAvailableSendBandwidth"), (Str.seriesReceive, "videoAvailableReceiveBandwidth")],
                          floor: 100, scale: 0.001),
                ChartSpec(title: Str.chartRoundTrip, unit: Str.unitMs,
                          series: [(Str.seriesVideo, "videoSendRttMs"), (Str.seriesAudio, "audioRttMs")], floor: 50),
            ]
        case .audio:
            return [
                ChartSpec(title: Str.chartPacketLoss, unit: Str.unitPercent,
                          series: [(Str.seriesSent, "audioSendPacketLossPercent"), (Str.seriesReceived, "audioReceivePacketLossPercent")],
                          floor: 2),
                ChartSpec(title: Str.chartJitter, unit: Str.unitMs,
                          series: [(Str.seriesSent, "audioSendJitterMs"), (Str.seriesReceived, "audioReceiveJitterMs")], floor: 20),
            ]
        case .video:
            return [
                ChartSpec(title: Str.chartBitrate, unit: Str.unitKbps,
                          series: [(Str.seriesSent, "videoSendBitrate"), (Str.seriesReceived, "videoReceiveBitrate")],
                          floor: 100, scale: 0.001),
                ChartSpec(title: Str.chartFrameRate, unit: Str.unitFps, series: [(Str.seriesSent, "videoSendFps")], floor: 15,
                          needsData: true),
                ChartSpec(title: Str.chartPacketLoss, unit: Str.unitPercent,
                          series: [(Str.seriesSent, "videoSendPacketLossPercent"), (Str.seriesReceived, "videoReceivePacketLossPercent")],
                          floor: 2),
                ChartSpec(title: Str.chartContentShareBitrate, unit: Str.unitKbps,
                          series: [(Str.seriesSent, "contentShareVideoSendBitrate")], floor: 100, scale: 0.001, needsData: true),
            ]
        }
    }
}

enum ChartScale {
    /// The smallest of 1, 2, 5 x 10^n at or above `max(value, floor)`.
    static func axisMax(_ value: Double, floor: Double) -> Double {
        let target = max(value, floor)
        guard target > 0, target.isFinite else { return max(1, floor) }
        let magnitude = pow(10, log10(target).rounded(.down))
        for step in [1.0, 2, 5] where step * magnitude >= target {
            return step * magnitude
        }
        return 10 * magnitude
    }

    /// At or above 100: an integer; below: one decimal, without a trailing ".0".
    static func format(_ value: Double) -> String {
        if value >= 100 { return String(Int(value.rounded())) }
        let tenths = (value * 10).rounded()
        if tenths.truncatingRemainder(dividingBy: 10) == 0 { return String(Int(tenths / 10)) }
        return String(format: "%.1f", tenths / 10)
    }
}

/// Network, Audio and Video tabs of chart cards. Only the shown tab draws; the model keeps the
/// samples while the panel or a tab is hidden.
final class MetricsPanel: PanelSection {
    private weak var model: MeetingModel?
    private let tabControl = UISegmentedControl(items: MetricsTab.allCases.map { $0.title })
    private let scroll = UIScrollView()
    private let list = UIStackView()
    private var cards: [MetricsTab: [ChartCard]] = [:]
    private var shownTab = MetricsTab.network

    init(model: MeetingModel) {
        self.model = model
        super.init(title: Str.mediaMetrics, closeLabel: Str.closeMediaMetrics)
        tabControl.selectedSegmentIndex = shownTab.rawValue
        tabControl.selectedSegmentTintColor = Palette.accentStrong
        tabControl.setTitleTextAttributes([.foregroundColor: Palette.accentContrast, .font: Fonts.body(13, .semibold)], for: .selected)
        tabControl.setTitleTextAttributes([.foregroundColor: Palette.text, .font: Fonts.body(13)], for: .normal)
        tabControl.accessibilityIdentifier = "metricsTabs"
        tabControl.addAction(UIAction { [weak self] _ in self?.tabChanged() }, for: .valueChanged)
        for tab in MetricsTab.allCases {
            cards[tab] = tab.charts.map { ChartCard(spec: $0) }
        }
        list.axis = .vertical
        list.spacing = Metrics.space3
        tabControl.translatesAutoresizingMaskIntoConstraints = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        list.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(tabControl)
        content.addSubview(scroll)
        scroll.addSubview(list)
        NSLayoutConstraint.activate([
            tabControl.topAnchor.constraint(equalTo: content.topAnchor, constant: 4),
            tabControl.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            tabControl.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: tabControl.bottomAnchor, constant: Metrics.space3),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            list.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            list.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -Metrics.space3),
            list.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 12),
            list.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -12),
        ])
        showTab(shownTab)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func didOpen() { reload() }

    private func tabChanged() {
        showTab(MetricsTab(rawValue: tabControl.selectedSegmentIndex) ?? .network)
        UIAccessibility.post(notification: .layoutChanged, argument: nil)
    }

    private func showTab(_ tab: MetricsTab) {
        shownTab = tab
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for card in cards[tab] ?? [] {
            list.addArrangedSubview(card)
        }
        reload()
    }

    /// Redraws the shown tab from the model's history.
    func reload() {
        guard let model = model else { return }
        let history = model.metricHistory
        for card in cards[shownTab] ?? [] {
            card.isHidden = card.spec.needsData && !card.spec.series.contains { history.hasData($0.metric) }
            if !card.isHidden {
                card.render(history)
            }
        }
    }
}

/// A chart card: "<Title> (<unit>)" and "<axis max> max", a 64 pt plot, then a legend of swatch, series
/// and latest value. One accessibility element: "<Title>, <unit>: <series> <latest>, ...".
final class ChartCard: UIView {
    let spec: ChartSpec
    private let maxLabel = UILabel.make(nil, font: Fonts.digits(12), color: Palette.textMuted, align: .right)
    private let plot = LineChartView()
    private var valueLabels: [UILabel] = []

    init(spec: ChartSpec) {
        self.spec = spec
        super.init(frame: .zero)
        backgroundColor = Palette.bg
        layer.cornerRadius = Metrics.radiusM
        layer.borderWidth = 1
        let titleLabel = UILabel.make(Str.chartTitle(spec.title, unit: spec.unit), font: Fonts.body(12, .semibold))
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        maxLabel.setContentHuggingPriority(.required, for: .horizontal)
        let header = UIStackView(arrangedSubviews: [titleLabel, maxLabel])
        header.spacing = Metrics.space2
        header.alignment = .firstBaseline
        plot.colors = spec.series.indices.map { ChartCard.color($0) }
        plot.translatesAutoresizingMaskIntoConstraints = false
        plot.heightAnchor.constraint(equalToConstant: 64).isActive = true
        let legend = UIStackView()
        legend.spacing = Metrics.space3
        legend.alignment = .center
        for (index, series) in spec.series.enumerated() {
            let swatch = UIView()
            swatch.backgroundColor = ChartCard.color(index)
            swatch.layer.cornerRadius = 1.5
            swatch.translatesAutoresizingMaskIntoConstraints = false
            swatch.widthAnchor.constraint(equalToConstant: 10).isActive = true
            swatch.heightAnchor.constraint(equalToConstant: 3).isActive = true
            let name = UILabel.make(series.label, font: Fonts.small, color: Palette.textMuted)
            let value = UILabel.make(Str.noValue, font: Fonts.digits(12, .semibold))
            value.accessibilityIdentifier = "chart-\(spec.title)-\(series.label)"
            valueLabels.append(value)
            let item = UIStackView(arrangedSubviews: [swatch, name, value])
            item.spacing = 5
            item.alignment = .center
            legend.addArrangedSubview(item)
        }
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        legend.addArrangedSubview(spacer)
        let column = UIStackView(arrangedSubviews: [header, plot, legend])
        column.axis = .vertical
        column.spacing = 4
        column.setCustomSpacing(6, after: plot)
        addSubview(column)
        column.pinEdges(to: self, insets: UIEdgeInsets(top: Metrics.space2, left: Metrics.space3,
                                                       bottom: Metrics.space3, right: Metrics.space3))
        isAccessibilityElement = true
        accessibilityTraits = [.image, .updatesFrequently]
        accessibilityIdentifier = "chart-\(spec.title)"
        updateBorder()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Series 0 accent, 1 success, 2 warning.
    static func color(_ index: Int) -> UIColor {
        [Palette.accent, Palette.success, Palette.warning][index % 3]
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateBorder()
    }

    private func updateBorder() {
        layer.borderColor = Palette.border.resolvedColor(with: traitCollection).cgColor
    }

    func render(_ history: MetricHistory) {
        let samples = spec.series.map { series in history.samples(series.metric).map { $0.map { $0 * spec.scale } } }
        let largest = samples.joined().compactMap { $0 }.max() ?? 0
        let axisMax = ChartScale.axisMax(largest, floor: spec.floor)
        maxLabel.text = Str.chartMax(ChartScale.format(axisMax))
        plot.axisMax = axisMax
        plot.samples = samples
        var spoken: [String] = []
        for (index, series) in spec.series.enumerated() {
            let text = samples[index].last.flatMap { $0 }.map { ChartScale.format($0) } ?? Str.noValue
            valueLabels[index].text = text
            spoken.append("\(series.label) \(text)")
        }
        accessibilityLabel = Str.chartSummary(spec.title, unit: spec.unit, values: spoken)
    }
}

/// The plot: the last `MetricHistory.capacity` samples, newest at the right edge,
/// a dashed grid line at half height, 2 pt lines with round joins; a missing sample breaks the line and
/// values above the axis maximum are clipped to the top.
final class LineChartView: UIView {
    var samples: [[Double?]] = [] { didSet { setNeedsDisplay() } }
    var axisMax: Double = 1
    var colors: [UIColor] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext(), axisMax > 0 else { return }
        // Inset by half the line width so lines at the top and bottom are not cut.
        let area = bounds.insetBy(dx: 0, dy: 1)
        context.saveGState()
        context.setStrokeColor(Palette.border.resolvedColor(with: traitCollection).cgColor)
        context.setLineWidth(1)
        context.setLineDash(phase: 0, lengths: [3, 3])
        context.move(to: CGPoint(x: area.minX, y: area.midY))
        context.addLine(to: CGPoint(x: area.maxX, y: area.midY))
        context.strokePath()
        context.restoreGState()
        context.setLineWidth(2)
        context.setLineJoin(.round)
        context.setLineCap(.round)
        let capacity = MetricHistory.capacity
        let step = area.width / CGFloat(capacity - 1)
        for (index, values) in samples.enumerated() {
            let color = index < colors.count ? colors[index] : ChartCard.color(index)
            context.setStrokeColor(color.resolvedColor(with: traitCollection).cgColor)
            let offset = capacity - values.count
            var drawing = false
            for (position, value) in values.enumerated() {
                guard let value = value else {
                    drawing = false
                    continue
                }
                let fraction = CGFloat(max(0, min(value, axisMax)) / axisMax)
                let point = CGPoint(x: area.minX + CGFloat(offset + position) * step, y: area.maxY - fraction * area.height)
                if drawing {
                    context.addLine(to: point)
                } else {
                    context.move(to: point)
                }
                drawing = true
            }
            context.strokePath()
        }
    }
}

extension UITextView {
    func scrollRangeToVisibleIfPossible(_ range: NSRange) {
        guard let text = attributedText, range.location < text.length else { return }
        scrollRangeToVisible(range)
    }
}

/// Captions bar: last three lines over the stage, speaker names in stable colours, hides
/// 6 s after the last update; tap opens the Transcript panel.
final class CaptionsBar: UIControl {
    private let label = UILabel.make(nil, font: Fonts.body(15), color: .white, lines: 0)
    private var hideWork: DispatchWorkItem?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Palette.mediaScrimStrong
        layer.cornerRadius = Metrics.radiusM
        label.isUserInteractionEnabled = false
        addSubview(label)
        label.pinEdges(to: self, insets: UIEdgeInsets(top: 8, left: 14, bottom: 8, right: 14))
        isHidden = true
        isAccessibilityElement = true
        accessibilityTraits = [.button, .updatesFrequently]
        accessibilityIdentifier = "captionsBar"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(_ lines: [TranscriptLine], size: String) {
        let points: CGFloat = size == "small" ? 13 : (size == "large" ? 20 : 15)
        let out = NSMutableAttributedString()
        for line in lines {
            if out.length > 0 { out.append(NSAttributedString(string: "\n")) }
            let color = Palette.speakers[AttendeeLook.speakerColorIndex(line.attendeeId)]
            out.append(TranscriptPanel.attributed(line, nameColor: color, textColor: .white, size: points, language: true))
        }
        label.attributedText = out
        accessibilityLabel = lines.map { "\($0.speaker): \($0.text)" }.joined(separator: "\n")
        isHidden = lines.isEmpty
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.isHidden = true }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
    }

    func hide() {
        hideWork?.cancel()
        isHidden = true
    }
}
