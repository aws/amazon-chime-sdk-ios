//
//  JoinViewController.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import AmazonChimeSDK
import UIKit

/// "Join a meeting": meeting + name fields, live lookup 400 ms after typing,
/// the media region for a new meeting, Continue / Start meeting, the settings gear and the version tag.
final class JoinViewController: UIViewController, UITextFieldDelegate, UIGestureRecognizerDelegate {
    private let config: DemoConfig
    var onContinue: ((_ meeting: String, _ name: String, _ region: String) -> Void)?
    var focusName = false

    private let scroll = UIScrollView()
    private let titleLabel = UILabel.make(Str.joinTitle, font: Fonts.cardTitle, align: .center)
    private let meetingField = DemoTextField()
    private let nameField = DemoTextField()
    private let status = PillLabel()
    private let regionField = UIStackView()
    private let regionButton = SelectButton(icon: Icon.globe(16))
    private let continueButton = DemoButton(Str.continueButton, style: .primary, large: true)
    private let settingsButton = DemoButton(nil, style: .ghost, icon: Icon.settings(18))
    private let progress = ProgressStrip()
    private var lookupSequence = 0
    private var lookupWork: DispatchWorkItem?
    private var meetingExists: Bool?
    private var regionChosen: Bool
    private var region: String
    private var nearestRequested = false
    private var meetingFromLink: String
    private var statusHeight: NSLayoutConstraint?
    private let actionsRow = UIStackView()
    private var busy = false
    private var configToken: UUID?

    init(config: DemoConfig) {
        self.config = config
        meetingFromLink = config.meeting
        regionChosen = !config.region.isEmpty
        region = config.region
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    deinit {
        if let token = configToken { config.removeListener(token) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Palette.bg
        buildLayout()
        configToken = config.addListener { [weak self] key in
            guard key == .joinInfoOverride else { return }
            self?.updateContinue()
            self?.render()
        }
        meetingField.text = config.meeting
        nameField.text = config.name
        updateContinue()
        updateRegionLabel()
        if !regionChosen { fetchNearestRegion() }
        lookupNow()
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)),
                                               name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if (meetingField.text ?? "").isEmpty {
            meetingField.becomeFirstResponder()
        } else if focusName || (nameField.text ?? "").isEmpty {
            nameField.becomeFirstResponder()
        }
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { .default }

    private func buildLayout() {
        scroll.keyboardDismissMode = .interactive
        scroll.alwaysBounceVertical = true
        view.addSubview(scroll)
        scroll.pinEdges(to: view)

        let card = CardView()
        card.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(card)
        let width = card.widthAnchor.constraint(equalToConstant: 420)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: scroll.contentLayoutGuide.centerXAnchor),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.leadingAnchor, constant: Metrics.space4),
            card.topAnchor.constraint(greaterThanOrEqualTo: scroll.contentLayoutGuide.topAnchor, constant: Metrics.space5),
            scroll.contentLayoutGuide.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            width,
        ])

        titleLabel.accessibilityTraits = .header
        // A tap outside the fields and buttons dismisses the keyboard.
        view.addGestureRecognizer({
            let tap = UITapGestureRecognizer(target: self, action: #selector(dismissKeyboard))
            tap.cancelsTouchesInView = false
            tap.delegate = self
            return tap
        }())

        meetingField.setMutedPlaceholder(Str.meetingPlaceholder)
        meetingField.accessibilityIdentifier = "editMeetingId"
        meetingField.accessibilityLabel = Str.meetingField
        meetingField.returnKeyType = .next
        meetingField.delegate = self
        meetingField.addTarget(self, action: #selector(meetingChanged), for: .editingChanged)

        nameField.setMutedPlaceholder(Str.namePlaceholder)
        nameField.accessibilityIdentifier = "editName"
        nameField.accessibilityLabel = Str.nameField
        nameField.autocapitalizationType = .words
        nameField.returnKeyType = .join
        nameField.delegate = self
        nameField.textContentType = .name
        nameField.addAction(UIAction { [weak self] _ in self?.updateContinue() }, for: .editingChanged)

        // Two lines tall whatever it says (or while the lookup runs), text centred, so Continue below it
        // stays put between an existing meeting, a new one and the lookup.
        status.isHidden = true
        status.label.numberOfLines = 2
        let height = status.heightAnchor.constraint(equalToConstant: statusBoxHeight())
        height.isActive = true
        statusHeight = height
        regionButton.addAction(UIAction { [weak self] _ in self?.pickRegion() }, for: .touchUpInside)
        regionField.axis = .vertical
        regionField.spacing = 6
        regionField.addArrangedSubview(fieldLabel(Str.mediaRegion))
        regionField.addArrangedSubview(regionButton)
        regionField.isHidden = true

        continueButton.accessibilityIdentifier = "buttonContinue"
        continueButton.addAction(UIAction { [weak self] _ in self?.submit() }, for: .touchUpInside)
        settingsButton.accessibilityLabel = Str.settings
        settingsButton.accessibilityIdentifier = "buttonSettings"
        settingsButton.contentEdgeInsets = .zero
        settingsButton.imageEdgeInsets = .zero
        // The gear follows Continue: its own size never wins in either direction.
        for axis in [NSLayoutConstraint.Axis.horizontal, .vertical] {
            settingsButton.setContentHuggingPriority(UILayoutPriority(1), for: axis)
            settingsButton.setContentCompressionResistancePriority(UILayoutPriority(1), for: axis)
        }
        settingsButton.addAction(UIAction { [weak self] _ in
            guard let self = self else { return }
            self.dismissKeyboard()
            MeetingModule.shared().presentSettings(from: self)
        }, for: .touchUpInside)
        let actions = actionsRow
        actions.addArrangedSubview(continueButton)
        actions.addArrangedSubview(settingsButton)
        actions.spacing = Metrics.space2
        actions.alignment = .center
        // Continue is at least 44 pt (taller with Dynamic Type); the gear is a square of the same height
        // with the same corner radius, its icon centred.
        NSLayoutConstraint.activate([
            continueButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            settingsButton.heightAnchor.constraint(equalTo: continueButton.heightAnchor),
            settingsButton.widthAnchor.constraint(equalTo: settingsButton.heightAnchor),
        ])

        // The region field (new meetings) sits under Continue and appears in place.
        let column = UIStackView(arrangedSubviews: [
            titleLabel,
            field(Str.meetingField, meetingField),
            status,
            field(Str.nameField, nameField),
            actions,
            regionField,
            progress,
        ])
        column.axis = .vertical
        column.spacing = Metrics.space4
        column.setCustomSpacing(Metrics.space5, after: titleLabel)
        card.addSubview(column)
        column.pinEdges(to: card, insets: UIEdgeInsets(top: 32, left: 24, bottom: 28, right: 24))
        // The card is centred on its part down to Continue, so the region field and the progress strip
        // grow it downwards and Continue stays put. It is centred in the scrolling content, which is the
        // screen's height when everything fits and grows (and scrolls) when it does not.
        let centred = UILayoutGuide()
        card.addLayoutGuide(centred)
        let centerY = centred.centerYAnchor.constraint(equalTo: scroll.contentLayoutGuide.centerYAnchor, constant: -20)
        centerY.priority = .defaultLow
        // The safe area's height: the automatic content inset already keeps clear of the status bar and home indicator.
        let fitsScreen = scroll.contentLayoutGuide.heightAnchor.constraint(equalTo: scroll.safeAreaLayoutGuide.heightAnchor)
        fitsScreen.priority = UILayoutPriority(UILayoutPriority.defaultLow.rawValue + 1)
        NSLayoutConstraint.activate([
            centred.topAnchor.constraint(equalTo: card.topAnchor),
            centred.bottomAnchor.constraint(equalTo: actions.bottomAnchor, constant: 28),
            scroll.contentLayoutGuide.heightAnchor.constraint(greaterThanOrEqualTo: scroll.safeAreaLayoutGuide.heightAnchor),
            fitsScreen, centerY,
        ])

        let version = UILabel.make(Str.versionTag(Versioning.sdkVersion()), font: Fonts.help, color: Palette.textMuted,
                                   align: .center)
        version.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(version)
        NSLayoutConstraint.activate([
            version.topAnchor.constraint(equalTo: card.bottomAnchor, constant: Metrics.space3),
            version.centerXAnchor.constraint(equalTo: card.centerXAnchor),
            version.bottomAnchor.constraint(lessThanOrEqualTo: scroll.contentLayoutGuide.bottomAnchor, constant: -Metrics.space5),
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Follows Dynamic Type.
        let height = statusBoxHeight()
        if statusHeight?.constant != height { statusHeight?.constant = height }
    }

    /// Two lines of the status text plus the pill's 8 pt top and bottom padding.
    private func statusBoxHeight() -> CGFloat {
        ceil(status.label.font.lineHeight * 2) + 16
    }

    private func fieldLabel(_ text: String) -> UILabel {
        let label = UILabel.make(text, font: Fonts.fieldLabel, color: Palette.textMuted)
        label.isAccessibilityElement = false
        return label
    }

    private func field(_ label: String, _ input: UIView) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: [fieldLabel(label), input])
        stack.axis = .vertical
        stack.spacing = 6
        return stack
    }

    // MARK: Lookup

    @objc private func meetingChanged() {
        meetingFromLink = ""
        updateContinue()
        lookupWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.lookupNow() }
        lookupWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(400), execute: work)
    }

    /// `GET meeting?title=`; out-of-order replies are dropped by a sequence number.
    private func lookupNow() {
        let title = (meetingField.text ?? "").trimmingCharacters(in: .whitespaces)
        lookupSequence += 1
        let sequence = lookupSequence
        guard !title.isEmpty else {
            meetingExists = nil
            render()
            return
        }
        MeetingModule.shared().api.lookup(title) { [weak self] lookup in
            guard let self = self, sequence == self.lookupSequence else { return }
            self.meetingExists = lookup?.exists
            if let lookup = lookup, lookup.exists, let mediaRegion = lookup.mediaRegion {
                self.region = mediaRegion
                self.updateRegionLabel()
            }
            self.render()
        }
    }

    /// Override join info replaces the fields and the lookup.
    private var hasJoinInfoOverride: Bool {
        JoinInfoOverride.parse(config.string(.joinInfoOverride)) != nil
    }

    private func render() {
        let title = (meetingField.text ?? "").trimmingCharacters(in: .whitespaces)
        let override = hasJoinInfoOverride
        let newMeeting = !override && !title.isEmpty && meetingExists == false
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.25) {
            // The box is there as soon as a meeting is entered; it is empty while the lookup runs.
            self.status.isHidden = title.isEmpty && !override
            self.status.isAccessibilityElement = override || (!title.isEmpty && self.meetingExists != nil)
            switch self.meetingExists {
            case _ where override:
                self.status.show(Str.joinInfoOverrideActive, kind: .warning)
            case .some(true):
                self.status.show(Str.meetingExists(DemoRegions.displayName(self.region)), kind: .live)
            case .some(false):
                if !self.meetingFromLink.isEmpty && title == self.meetingFromLink {
                    self.status.show(Str.meetingNotRunning, kind: .warning)
                } else {
                    self.status.show(Str.meetingNew, kind: .plain)
                }
            case .none:
                self.status.show("", kind: .plain)
            }
        }
        // No animation: it appears or disappears in place under Continue.
        regionField.isHidden = !newMeeting
        continueButton.setTitle(newMeeting ? Str.startMeeting : Str.continueButton, for: .normal)
    }

    private func fetchNearestRegion() {
        guard !nearestRequested else { return }
        nearestRequested = true
        let fallback = DemoRegions.isKnown(AppConfiguration.region) ? AppConfiguration.region : DemoRegions.fallback
        if region.isEmpty { region = fallback }
        updateRegionLabel()
        DemoApi.nearestRegion { [weak self] nearest in
            guard let self = self, let nearest = nearest, self.meetingExists != true, !self.regionChosen else { return }
            self.region = nearest
            self.updateRegionLabel()
        }
    }

    private func updateRegionLabel() {
        if region.isEmpty { region = DemoRegions.fallback }
        regionButton.setValue(DemoRegions.displayName(region), accessibilityName: Str.mediaRegion)
    }

    private func pickRegion() {
        dismissKeyboard()
        var choices = DemoRegions.all
        if !DemoRegions.isKnown(region) {
            choices.insert(OptionChoice(value: region, label: region), at: 0)
        }
        let items: [SheetItem] = choices.map { choice -> SheetItem in
            SheetItem.action(SheetAction(choice.label, checked: choice.value == region) { [weak self] in
                self?.region = choice.value
                self?.regionChosen = true
                self?.updateRegionLabel()
            })
        }
        SheetViewController.present(from: self, title: Str.mediaRegion, items: items)
    }

    // MARK: Submit

    private func submit() {
        let meeting = (meetingField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let name = (nameField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if hasJoinInfoOverride {
            dismissKeyboard()
            setBusy(true)
            onContinue?(meeting, String(name.prefix(55)), region)
            return
        }
        guard !meeting.isEmpty else {
            meetingField.becomeFirstResponder()
            return
        }
        guard !name.isEmpty else {
            nameField.becomeFirstResponder()
            return
        }
        dismissKeyboard()
        setBusy(true)
        onContinue?(meeting, String(name.prefix(55)), region)
    }

    func setBusy(_ busy: Bool) {
        self.busy = busy
        updateContinue()
        meetingField.isEnabled = !busy
        nameField.isEnabled = !busy
        progress.setRunning(busy, label: Str.connecting)
    }

    private func updateContinue() {
        continueButton.isEnabled = !busy && (hasJoinInfoOverride
            || JoinRequest.canSubmit(meeting: meetingField.text ?? "", name: nameField.text ?? ""))
    }

    // MARK: UITextFieldDelegate

    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        guard textField === nameField else { return true }
        let current = (textField.text ?? "") as NSString
        return current.replacingCharacters(in: range, with: string).count <= 55
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if textField === meetingField {
            nameField.becomeFirstResponder()
        } else {
            submit()
        }
        return true
    }

    @objc private func dismissKeyboard() {
        view.endEditing(true)
    }

    // MARK: UIGestureRecognizerDelegate

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var touched = touch.view
        while let current = touched, current !== view {
            if current is UIControl { return false }
            touched = current.superview
        }
        return true
    }

    /// The content can scroll above the keyboard; the focused field, and the Continue row with it when
    /// both fit, scroll into view.
    @objc private func keyboardChanged(_ notification: Notification) {
        let overlap = max(0, view.keyboardOverlap(notification) - view.safeAreaInsets.bottom)
        scroll.contentInset.bottom = overlap
        scroll.verticalScrollIndicatorInsets.bottom = overlap
        guard overlap > 0, let field = [meetingField, nameField].first(where: { $0.isFirstResponder }) else { return }
        view.layoutIfNeeded()
        let fieldRect = scroll.convert(field.bounds, from: field).insetBy(dx: 0, dy: -12)
        let withContinue = fieldRect.union(scroll.convert(actionsRow.bounds, from: actionsRow).insetBy(dx: 0, dy: -12))
        let visible = scroll.bounds.height - scroll.adjustedContentInset.top - scroll.adjustedContentInset.bottom
        scroll.scrollRectToVisible(withContinue.height <= visible ? withContinue : fieldRect, animated: true)
    }
}
