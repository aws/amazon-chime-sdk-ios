//
//  PanelsView.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import AmazonChimeSDK
import UIKit

// The side panel (spec 3.5): People, Chat and Transcript stack (several open at once, equal heights);
// Media metrics takes the panel alone. On phones it fills the stage above the dock.

enum PanelKind: CaseIterable {
    case people, chat, transcript, metrics
}

final class PanelHost: UIView {
    private let stack = UIStackView()
    private(set) var open: [PanelKind] = []
    private var sections: [PanelKind: PanelSection] = [:]
    var onChange: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Palette.bgElevated
        stack.axis = .vertical
        stack.distribution = .fillEqually
        addSubview(stack)
        stack.pinEdges(to: self)
        isHidden = true
        layer.borderWidth = 1
        layer.borderColor = Palette.border.resolvedColor(with: traitCollection).cgColor
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func register(_ kind: PanelKind, _ section: PanelSection) {
        sections[kind] = section
        section.onClose = { [weak self] in self?.toggle(kind) }
    }

    func isOpen(_ kind: PanelKind) -> Bool { open.contains(kind) }

    /// Media metrics alone; the others close it and stack together.
    func toggle(_ kind: PanelKind) {
        if let index = open.firstIndex(of: kind) {
            open.remove(at: index)
        } else if kind == .metrics {
            open = [.metrics]
        } else {
            open.removeAll { $0 == .metrics }
            open.append(kind)
        }
        render()
    }

    func close(_ kind: PanelKind) {
        if isOpen(kind) { toggle(kind) }
    }

    private func render() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for kind in PanelKind.allCases where open.contains(kind) {
            if let section = sections[kind] {
                stack.addArrangedSubview(section)
                section.didOpen()
            }
        }
        isHidden = open.isEmpty
        onChange?()
        UIAccessibility.post(notification: .screenChanged, argument: stack.arrangedSubviews.first)
    }
}

/// A panel section: header (title, badges, close X) over its content.
class PanelSection: UIView {
    let titleLabel = UILabel.make(nil, font: Fonts.body(14, .semibold))
    let header = UIStackView()
    let content = UIView()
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
        let divider = UIView()
        divider.backgroundColor = Palette.border
        divider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(divider)
        addSubview(header)
        addSubview(content)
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
            heightAnchor.constraint(greaterThanOrEqualToConstant: 120),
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
        handBadge.backgroundColor = UIColor(hex: 0xF5A524, alpha: 0.22)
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
        // The old demo's identifiers, kept for existing UI tests: "<name>" and "<name> Muted|Speaking|Not Speaking".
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
            composer.topAnchor.constraint(equalTo: composerBar.topAnchor, constant: 8),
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

    override func didOpen() {
        reload()
        updateComposer()
        DispatchQueue.main.async { self.composer.becomeFirstResponder() }
    }

    func updateComposer() {
        let demoted = model?.replicaDemoted ?? false
        composer.isEditable = !demoted
        sendButton.isEnabled = !demoted && !(composer.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        placeholder.text = demoted ? Str.replicaCannotSend : Str.messageEveryone
        placeholder.isHidden = !(composer.text ?? "").isEmpty
    }

    /// Appends messages that arrived since the last render, grouped by sender.
    func reload() {
        guard let model = model else { return }
        let nearBottom = scroll.contentOffset.y + scroll.bounds.height >= scroll.contentSize.height - 24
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

    private func scrollToBottom(animated: Bool) {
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

    init(model: MeetingModel) {
        self.model = model
        super.init(title: Str.transcript, closeLabel: Str.closeTranscript)
        textView.isEditable = false
        textView.backgroundColor = .clear
        textView.textContainerInset = UIEdgeInsets(top: 4, left: 10, bottom: 8, right: 10)
        textView.accessibilityIdentifier = "transcript"
        content.addSubview(textView)
        textView.pinEdges(to: content)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func didOpen() { reload() }

    func reload() {
        guard let model = model else { return }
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
        textView.attributedText = out
        let bottom = NSRange(location: max(0, out.length - 1), length: 1)
        textView.scrollRangeToVisibleIfPossible(bottom)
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

/// The SDK's metrics as a plain sorted list (charts are not in round 1). Row identifiers
/// `<metric> metric` / `<metric> value` match the old Metrics tab for the Device Farm scripts.
final class MetricsPanel: PanelSection {
    private weak var model: MeetingModel?
    private let scroll = UIScrollView()
    private let list = UIStackView()

    init(model: MeetingModel) {
        self.model = model
        super.init(title: Str.mediaMetrics, closeLabel: Str.closeMediaMetrics)
        list.axis = .vertical
        list.spacing = 6
        content.addSubview(scroll)
        scroll.pinEdges(to: content)
        scroll.addSubview(list)
        list.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            list.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 4),
            list.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -8),
            list.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 14),
            list.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -14),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func didOpen() { reload() }

    func reload() {
        guard let model = model else { return }
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if model.metrics.isEmpty {
            list.addArrangedSubview(UILabel.make(Str.noMetricsYet, font: Fonts.small, color: Palette.textMuted))
            return
        }
        for (name, value) in model.metrics {
            let key = UILabel.make(name, font: Fonts.mono(12), color: Palette.textMuted)
            key.accessibilityIdentifier = "\(name) metric"
            let text = UILabel.make(value, font: Fonts.mono(12), align: .right)
            text.accessibilityIdentifier = "\(name) value"
            let row = UIStackView(arrangedSubviews: [key, text])
            row.spacing = Metrics.space3
            list.addArrangedSubview(row)
        }
    }
}

extension UITextView {
    func scrollRangeToVisibleIfPossible(_ range: NSRange) {
        guard let text = attributedText, range.location < text.length else { return }
        scrollRangeToVisible(range)
    }
}

/// Captions bar (spec 3.7): last three lines over the stage, speaker names in stable colours, hides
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
