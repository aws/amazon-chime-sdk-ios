//
//  MeetingViewController.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import AmazonChimeSDK
import ReplayKit
import UIKit

/// The meeting screen in its phone form: floating header pills, the stage,
/// and a flat dock Mic, Camera, People, Chat, More, Leave (tablets add Share) that hides after 4 s.
final class MeetingViewController: UIViewController {
    let model: MeetingModel
    private let config: DemoConfig

    private let stage = StageView()
    private let dock = UIView()
    private let dockStack = UIStackView()
    private let micButton = DockButton(kind: .device)
    private let cameraButton = DockButton(kind: .device)
    private let shareButton = DockButton(kind: .feature)
    private let peopleButton = DockButton(kind: .feature)
    private let chatButton = DockButton(kind: .feature)
    private let panelHost = PanelHost()
    private lazy var peoplePanel = PeoplePanel(model: model)
    private lazy var chatPanel = ChatPanel(model: model)
    private lazy var transcriptPanel = TranscriptPanel(model: model)
    private lazy var metricsPanel = MetricsPanel(model: model)
    private let captionsBar = CaptionsBar()
    private let moreButton = DockButton(kind: .plain)
    private let leaveButton = DockButton(kind: .danger)
    private let titlePill = UIControl()
    private let titleLabel = UILabel.make(nil, font: Fonts.body(13, .semibold), color: .white)
    private let timerLabel = UILabel.make(nil, font: Fonts.body(12), color: UIColor(white: 1, alpha: 0.8))
    private let connectionPill = PillLabel()
    private let inviteBanner = UIView()
    private let inviteBannerLabel = UILabel()
    private let holdBanner = UIView()
    private var inviteBannerDismissed = false
    private var dockHidden = false
    private var hideWork: DispatchWorkItem?
    private var dockBottom: NSLayoutConstraint?
    private var sheetTop: NSLayoutConstraint?
    private var panelAboveKeyboard: NSLayoutConstraint?
    /// Phone layout: bottom-sheet panels, Share in More, a dock that hides.
    private var phoneLayout = true
    private var sheetConstraints: [NSLayoutConstraint] = []
    private var sideConstraints: [NSLayoutConstraint] = []
    /// `MeetingPictureInPicture` on iOS 15+.
    private var pictureInPicture: AnyObject?
    private var configToken: UUID?
    private var broadcastPicker: UIView?

    init(model: MeetingModel) {
        self.model = model
        config = model.config
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    deinit {
        if let token = configToken { config.removeListener(token) }
    }

    /// The stage is dark in both themes.
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override var prefersHomeIndicatorAutoHidden: Bool { dockHidden }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Palette.bg
        phoneLayout = wantsPhoneLayout
        buildStage()
        buildHeader()
        buildBanners()
        buildDock()
        buildPanels()
        applyLayoutMode()
        buildBroadcastPicker()
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)),
                                               name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(voiceOverChanged),
                                               name: UIAccessibility.voiceOverStatusDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appBecameActive),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
        model.onEvent = { [weak self] event in self?.handle(event) }
        configToken = config.addListener { [weak self] key in self?.configChanged(key) }
        stage.model = model
        stage.showAttendeeIds = config.bool(.developerMode)
        stage.onTileMenu = { [weak self] id in self?.openTileMenu(id) }
        // With VoiceOver the dock stays: a double-tap on the stage does not hide it.
        stage.onEmptyTap = { [weak self] in
            guard !UIAccessibility.isVoiceOverRunning else { return }
            self?.toggleDock()
        }
        stage.onRendered = { [weak self] in self?.updatePictureInPicture() }
        setUpPictureInPicture()
        renderAll()
        scheduleAutoHide()
    }

    // A full-screen Settings makes this screen disappear and appear again, so what viewWillDisappear turns
    // off is turned on here.
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        UIApplication.shared.isIdleTimerDisabled = true
        if #available(iOS 15.0, *), let pip = pictureInPicture as? MeetingPictureInPicture {
            pip.resume()
            updatePictureInPicture()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        UIApplication.shared.isIdleTimerDisabled = false
        if #available(iOS 15.0, *) {
            (pictureInPicture as? MeetingPictureInPicture)?.stop()
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if isViewLoaded && wantsPhoneLayout != phoneLayout { applyLayoutMode() }
        inviteBanner.layer.borderColor = Palette.border.resolvedColor(with: traitCollection).cgColor
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        stage.bottomInset = dockHidden ? 0 : dock.bounds.height
    }

    /// Every phone (also a Plus / Max in landscape) and a narrow iPad window.
    private var wantsPhoneLayout: Bool {
        traitCollection.userInterfaceIdiom == .phone || traitCollection.horizontalSizeClass == .compact
    }

    /// Phone layout: the bottom sheet, Share in More, a dock that hides. Otherwise the side panel and
    /// Share in the dock. Applied at load and again when the window's size class changes.
    private func applyLayoutMode() {
        phoneLayout = wantsPhoneLayout
        NSLayoutConstraint.deactivate(phoneLayout ? sideConstraints : sheetConstraints)
        NSLayoutConstraint.activate(phoneLayout ? sheetConstraints : sideConstraints)
        panelHost.setSheet(phoneLayout)
        dockStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        dockButtons().forEach { dockStack.addArrangedSubview($0) }
        if !phoneLayout { setDockHidden(false) }
        renderDock()
    }

    // MARK: Layout

    /// Edge to edge, under the status bar and the home indicator; the dock floats over its bottom edge.
    private func buildStage() {
        // Dark in both themes, like the tiles, so the light status bar reads over an empty stage too.
        stage.overrideUserInterfaceStyle = .dark
        view.addSubview(stage)
        stage.pinEdges(to: view)
        stage.accessibilityIdentifier = "stage"
    }

    private func buildHeader() {
        titlePill.backgroundColor = Palette.mediaScrimStrong
        titlePill.layer.cornerRadius = Metrics.radiusM
        let info = UIImageView(image: Icon.info(14)?.withRenderingMode(.alwaysTemplate))
        info.tintColor = .white
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.text = model.meetingTitle
        timerLabel.font = Fonts.digits(12)
        let row = UIStackView(arrangedSubviews: [info, titleLabel, timerLabel])
        row.spacing = 6
        row.alignment = .center
        row.isUserInteractionEnabled = false
        titlePill.addSubview(row)
        row.pinEdges(to: titlePill, insets: UIEdgeInsets(top: 4, left: 8, bottom: 4, right: 8))
        titlePill.isAccessibilityElement = true
        titlePill.accessibilityTraits = .button
        titlePill.accessibilityIdentifier = "buttonMeetingInfo"
        titlePill.addAction(UIAction { [weak self] _ in self?.showMeetingDetails() }, for: .touchUpInside)
        view.addSubview(titlePill)
        titlePill.translatesAutoresizingMaskIntoConstraints = false

        connectionPill.layer.cornerRadius = Metrics.radiusM
        connectionPill.isHidden = true
        view.addSubview(connectionPill)
        connectionPill.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            titlePill.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            titlePill.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            titlePill.trailingAnchor.constraint(lessThanOrEqualTo: connectionPill.leadingAnchor, constant: -8),
            titleLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 200),
            connectionPill.centerYAnchor.constraint(equalTo: titlePill.centerYAnchor),
            connectionPill.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -8),
        ])
    }

    private func buildBanners() {
        inviteBanner.backgroundColor = Palette.bgElevated
        inviteBanner.layer.cornerRadius = Metrics.radiusL
        inviteBanner.layer.borderWidth = 1
        inviteBanner.layer.borderColor = Palette.border.resolvedColor(with: traitCollection).cgColor
        inviteBannerLabel.attributedText = NSAttributedString(string: Str.onlyOneHere,
                                                        attributes: [.font: Fonts.body(13, .semibold),
                                                                     .foregroundColor: Palette.text])
        inviteBannerLabel.numberOfLines = 0
        inviteBannerLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let share = DemoButton(Str.share, style: .primary, small: true, icon: Icon.shareUp(12))
        share.accessibilityIdentifier = "buttonInviteShare"
        share.addAction(UIAction { [weak self, weak share] _ in self?.shareJoinLink(from: share) }, for: .touchUpInside)
        let copy = DemoButton(Str.copyLink, style: .ghost, small: true, icon: Icon.copy(12))
        copy.accessibilityIdentifier = "buttonInviteCopyLink"
        copy.addAction(UIAction { [weak self] _ in self?.copyJoinLink() }, for: .touchUpInside)
        for button in [share, copy] {
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        let close = IconButton(Icon.close(12), label: Str.dismiss, size: 28, tint: Palette.textMuted)
        close.addAction(UIAction { [weak self] _ in
            self?.inviteBannerDismissed = true
            self?.renderBanner()
        }, for: .touchUpInside)
        let row = UIStackView(arrangedSubviews: [inviteBannerLabel, share, copy, close])
        row.spacing = Metrics.space3
        row.alignment = .center
        inviteBanner.addSubview(row)
        row.pinEdges(to: inviteBanner, insets: UIEdgeInsets(top: 6, left: 14, bottom: 6, right: 6))
        view.addSubview(inviteBanner)
        inviteBanner.translatesAutoresizingMaskIntoConstraints = false

        holdBanner.backgroundColor = Palette.bgElevated
        holdBanner.layer.cornerRadius = Metrics.radiusL
        let resume = DemoButton(Str.resume, style: .primary, small: true)
        resume.addAction(UIAction { [weak self] _ in self?.model.resumeCallKitMeeting() }, for: .touchUpInside)
        let holdRow = UIStackView(arrangedSubviews: [UILabel.make(Str.callOnHold, font: Fonts.body(13)), resume])
        holdRow.spacing = Metrics.space3
        holdRow.alignment = .center
        holdBanner.addSubview(holdRow)
        holdRow.pinEdges(to: holdBanner, insets: UIEdgeInsets(top: 6, left: 14, bottom: 6, right: 6))
        holdBanner.isHidden = true
        view.addSubview(holdBanner)
        holdBanner.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            inviteBanner.topAnchor.constraint(equalTo: titlePill.bottomAnchor, constant: 8),
            inviteBanner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            inviteBanner.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            inviteBanner.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -8),
            holdBanner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            holdBanner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
    }

    private func buildDock() {
        dock.backgroundColor = Palette.bgElevated
        let border = UIView()
        border.backgroundColor = Palette.border
        border.translatesAutoresizingMaskIntoConstraints = false
        dock.addSubview(border)
        dockStack.distribution = .equalSpacing
        dockStack.alignment = .center
        dockStack.translatesAutoresizingMaskIntoConstraints = false
        dock.addSubview(dockStack)
        view.addSubview(dock)
        dock.translatesAutoresizingMaskIntoConstraints = false
        let bottom = dock.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        dockBottom = bottom
        let maxWidth = dockStack.widthAnchor.constraint(lessThanOrEqualToConstant: 560)
        let fill = dockStack.widthAnchor.constraint(equalTo: dock.safeAreaLayoutGuide.widthAnchor, constant: -16)
        fill.priority = .defaultHigh
        NSLayoutConstraint.activate([
            dock.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            dock.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottom,
            border.topAnchor.constraint(equalTo: dock.topAnchor),
            border.leadingAnchor.constraint(equalTo: dock.leadingAnchor),
            border.trailingAnchor.constraint(equalTo: dock.trailingAnchor),
            border.heightAnchor.constraint(equalToConstant: 1),
            dockStack.topAnchor.constraint(equalTo: dock.topAnchor, constant: 8),
            dockStack.centerXAnchor.constraint(equalTo: dock.centerXAnchor),
            dockStack.bottomAnchor.constraint(equalTo: dock.safeAreaLayoutGuide.bottomAnchor, constant: -8),
            maxWidth, fill,
        ])

        micButton.accessibilityIdentifier = "buttonMute"
        micButton.useMicLevelIcon()
        micButton.addAction(UIAction { [weak self] _ in self?.toggleMute() }, for: .touchUpInside)
        cameraButton.accessibilityIdentifier = "buttonCamera"
        cameraButton.addAction(UIAction { [weak self] _ in self?.toggleCamera() }, for: .touchUpInside)
        shareButton.accessibilityIdentifier = "buttonShare"
        shareButton.addAction(UIAction { [weak self] _ in self?.dockTapped { self?.openShareMenu() } }, for: .touchUpInside)
        moreButton.accessibilityIdentifier = "buttonMore"
        moreButton.setIcon(Icon.ellipsis(22), label: Str.more)
        moreButton.addAction(UIAction { [weak self] _ in self?.dockTapped { self?.openMoreMenu() } }, for: .touchUpInside)
        leaveButton.accessibilityIdentifier = "buttonLeave"
        leaveButton.setIcon(Icon.logOut(20), label: Str.leave)
        leaveButton.addAction(UIAction { [weak self] _ in self?.dockTapped { self?.confirmLeave(endForm: false) } },
                              for: .touchUpInside)
        peopleButton.accessibilityIdentifier = "buttonPeople"
        peopleButton.setIcon(Icon.users(22), label: Str.people)
        peopleButton.addAction(UIAction { [weak self] _ in self?.dockTapped { self?.togglePanel(.people) } }, for: .touchUpInside)
        chatButton.accessibilityIdentifier = "buttonChat"
        chatButton.setIcon(Icon.chat(22), label: Str.chat)
        chatButton.badge.backgroundColor = Palette.accentStrong
        chatButton.badge.textColor = .white
        chatButton.addAction(UIAction { [weak self] _ in self?.dockTapped { self?.togglePanel(.chat) } }, for: .touchUpInside)
    }

    /// Phone layout: Mic, Camera, People, Chat, More, Leave (Share is in More); otherwise Share after Camera.
    private func dockButtons() -> [UIView] {
        let share: [UIView] = phoneLayout ? [] : [shareButton]
        return [micButton, cameraButton] + share + [peopleButton, chatButton, moreButton, leaveButton]
    }

    private func toggleMute() {
        Haptics.toggle()
        dockTapped { model.toggleMute() }
    }

    private func toggleCamera() {
        Haptics.toggle()
        dockTapped { model.toggleCamera() }
    }

    /// Phone layout: a bottom sheet over the lower two thirds, above the dock, over a backdrop that dims
    /// the rest of the screen. Otherwise a 340 pt card on the right above the dock. Both constraint sets
    /// are built here; `applyLayoutMode` activates one.
    private func buildPanels() {
        panelHost.register(.people, peoplePanel)
        panelHost.register(.chat, chatPanel)
        panelHost.register(.transcript, transcriptPanel)
        panelHost.register(.metrics, metricsPanel)
        panelHost.onChange = { [weak self] in self?.panelsChanged() }
        panelHost.onClosed = { [weak self] kinds in self?.focusAfterClosing(kinds) }
        view.insertSubview(panelHost, belowSubview: dock)
        panelHost.translatesAutoresizingMaskIntoConstraints = false
        let aboveKeyboard = panelHost.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor)
        panelAboveKeyboard = aboveKeyboard
        let low = panelHost.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        low.priority = .defaultHigh
        let topThird = UILayoutGuide()
        view.addLayoutGuide(topThird)
        let top = panelHost.topAnchor.constraint(equalTo: topThird.bottomAnchor)
        top.priority = UILayoutPriority(999)
        sheetTop = top
        NSLayoutConstraint.activate([
            panelHost.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            panelHost.topAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.topAnchor),
            panelHost.bottomAnchor.constraint(lessThanOrEqualTo: dock.topAnchor),
            aboveKeyboard, low,
            topThird.topAnchor.constraint(equalTo: view.topAnchor),
            topThird.heightAnchor.constraint(equalTo: view.heightAnchor, multiplier: 1.0 / 3),
        ])
        sheetConstraints = [
            panelHost.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            top,
        ]
        sideConstraints = [
            panelHost.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            panelHost.widthAnchor.constraint(equalToConstant: 340),
        ]
        captionsBar.addAction(UIAction { [weak self] _ in self?.togglePanel(.transcript, forceOpen: true) }, for: .touchUpInside)
        view.insertSubview(captionsBar, belowSubview: panelHost)
        captionsBar.translatesAutoresizingMaskIntoConstraints = false
        let captionsWidth = captionsBar.widthAnchor.constraint(lessThanOrEqualToConstant: 900)
        // Above the dock while it shows, else above the home indicator.
        let captionsLow = captionsBar.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        captionsLow.priority = .defaultLow
        NSLayoutConstraint.activate([
            captionsBar.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            captionsBar.bottomAnchor.constraint(lessThanOrEqualTo: dock.topAnchor, constant: -12),
            captionsBar.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            captionsLow,
            captionsBar.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            captionsWidth,
        ])
        view.insertSubview(panelHost.backdrop, belowSubview: panelHost)
        panelHost.backdrop.pinEdges(to: view)
    }

    /// VoiceOver: after a panel closes, focus returns to the dock button that opened it.
    private func focusAfterClosing(_ kinds: [PanelKind]) {
        let target: UIView
        switch kinds.first {
        case .people?: target = peopleButton
        case .chat?: target = chatButton
        default: target = moreButton
        }
        UIAccessibility.post(notification: .screenChanged, argument: target)
    }

    @objc private func voiceOverChanged() {
        if UIAccessibility.isVoiceOverRunning { setDockHidden(false) }
    }

    /// Chat: the panel's bottom moves to the keyboard's top. The sheet's top stays a third down unless
    /// that leaves under 200 pt above the keyboard; then it rises just enough, never under the status bar.
    @objc private func keyboardChanged(_ notification: Notification) {
        let overlap = view.keyboardOverlap(notification)
        panelAboveKeyboard?.constant = -overlap
        let room = view.bounds.height - overlap - view.bounds.height / 3
        sheetTop?.constant = overlap > 0 ? -max(0, 200 - room) : 0
        let keepLatest = panelHost.isOpen(.chat) && chatPanel.isScrolledToBottom
        let duration = notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : duration) {
            self.view.layoutIfNeeded()
            if keepLatest { self.chatPanel.scrollToBottom(animated: false) }
        }
    }

    private func togglePanel(_ kind: PanelKind, forceOpen: Bool = false) {
        if forceOpen && panelHost.isOpen(kind) { return }
        panelHost.toggle(kind)
    }

    private func panelsChanged() {
        model.chatPanelOpen = panelHost.isOpen(.chat)
        if panelHost.open.isEmpty {
            view.endEditing(true)
            becomeFirstResponder()
            scheduleAutoHide()
        } else {
            setDockHidden(false)
        }
        renderDock()
    }

    private func buildBroadcastPicker() {
        #if !targetEnvironment(simulator)
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        picker.preferredExtension = AppConfiguration.broadcastBundleId
        picker.showsMicrophoneButton = false
        picker.alpha = 0.01
        picker.isUserInteractionEnabled = false
        picker.isAccessibilityElement = false
        view.addSubview(picker)
        broadcastPicker = picker
        #endif
    }

    // MARK: Events

    private func handle(_ event: MeetingEvent) {
        switch event {
        case .stage:
            stage.render()
            renderBanner()
            renderDock()
        case .roster:
            stage.render()
            renderBanner()
            renderDock()
            if panelHost.isOpen(.people) { peoplePanel.reload() }
        case .levels:
            stage.refreshStatus()
            renderMic()
            if panelHost.isOpen(.people) { peoplePanel.refresh() }
        case .mute:
            renderMic()
        case .localVideo, .share, .promotion:
            renderDock()
            stage.render()
            if panelHost.isOpen(.chat) { chatPanel.updateComposer() }
        case .connection:
            renderConnection()
        case .timer, .started:
            timerLabel.text = MeetingClock.format(seconds: model.elapsedSeconds)
            updateTitleAccessibility()
        case let .reaction(_, emoji, sender):
            stage.floatReaction(emoji, sender: sender)
        case .hands:
            stage.refreshStatus()
            renderDock()
            if panelHost.isOpen(.people) { peoplePanel.reload() }
            if panelHost.isOpen(.chat) { chatPanel.updateComposer() }
        case .chat:
            if panelHost.isOpen(.chat) { chatPanel.reload() }
            renderDock()
        case .transcript:
            if panelHost.isOpen(.transcript) { transcriptPanel.reload() }
            if model.captionsVisible {
                captionsBar.show(model.recentCaptions, size: config.string(.captionsSize))
            }
        case .transcription:
            if !model.captionsVisible { captionsBar.hide() }
            if !model.transcriptionActive { panelHost.close(.transcript) }
        case .metrics:
            if panelHost.isOpen(.metrics) { metricsPanel.reload() }
        }
    }

    private func configChanged(_ key: OptionKey) {
        switch key {
        case .videoOnlyStage:
            model.replan()
        case .mirrorSelfView:
            model.videoModel.mirrorSelfView = config.bool(.mirrorSelfView)
            stage.render()
        case .developerMode:
            stage.showAttendeeIds = config.bool(.developerMode)
            stage.render()
            if !config.bool(.developerMode) { panelHost.close(.metrics) }
        case .backgroundEffect:
            renderDock()
        case .captionsSize:
            if model.captionsVisible { captionsBar.show(model.recentCaptions, size: config.string(.captionsSize)) }
        case .noiseSuppression:
            model.applyNoiseSuppression()
        default:
            break
        }
    }

    private func renderAll() {
        stage.render()
        renderDock()
        renderConnection()
        renderBanner()
        timerLabel.text = MeetingClock.format(seconds: model.elapsedSeconds)
    }

    private func renderMic() {
        if !model.audioDevicesOption.microphone {
            // A tap explains why and offers Settings.
            micButton.render(on: false, enabled: true)
            micButton.setIcon(Icon.micOff(22), label: Str.microphoneBlockedLabel)
            micButton.showDot(false)
            return
        }
        if model.listenOnly {
            // No microphone: a muted, marked button; a tap explains and offers Settings.
            micButton.render(on: false, enabled: true)
            micButton.setIcon(Icon.micOff(22), label: Str.microphoneBlockedLabel)
            micButton.showDot(true, color: Palette.warning)
            return
        }
        micButton.showDot(false)
        let muted = model.isMuted
        micButton.render(on: !muted, enabled: !model.replicaDemoted)
        micButton.micLevel?.setLevel(muted ? 0 : (model.roster[model.localAttendeeId]?.level ?? 0))
        micButton.setIcon(muted ? Icon.micOff(22) : nil, label: muted ? Str.unmute : Str.mute)
    }

    private func renderDock() {
        renderMic()
        let videoOn = model.isLocalVideoOn
        let effectOn = config.string(.backgroundEffect) != "none" && videoOn
        let cameraLabel = videoOn ? Str.stopVideo : Str.startVideo
        cameraButton.setIcon(videoOn ? Icon.video(22) : Icon.videoOff(22),
                             label: effectOn ? Str.withBackgroundEffect(cameraLabel) : cameraLabel)
        cameraButton.render(on: videoOn, enabled: !model.videoDisabled && !model.replicaDemoted)
        cameraButton.showDot(effectOn)
        let sharing = isSharing
        shareButton.setIcon(sharing ? Icon.screenShareOff(22) : Icon.screenShare(22), label: sharing ? Str.stopShare : Str.share)
        shareButton.render(on: sharing, enabled: !model.contentDisabled && !model.replicaDemoted)
        peopleButton.render(on: panelHost.isOpen(.people), enabled: true)
        peopleButton.setBadge(model.peopleCount, spoken: Str.peopleCount(model.peopleCount))
        chatButton.render(on: panelHost.isOpen(.chat), enabled: true)
        chatButton.setBadge(model.unreadChat, spoken: Str.unreadCount(model.unreadChat))
        holdBanner.isHidden = !model.isOnHold
    }

    private var isSharing: Bool {
        model.screenShareModel.inAppCaptureModel.isSharing || broadcastSharing
    }

    /// Your broadcast extension is broadcasting, or its content attendee is in the roster.
    private var broadcastSharing: Bool {
        model.ownContentPresent || model.screenShareModel.broadcastCaptureModel.isActive
    }

    private func renderConnection() {
        switch model.connection {
        case .good:
            connectionPill.isHidden = true
        case .poor:
            connectionPill.isHidden = false
            connectionPill.show(Str.weakConnectionShort, kind: .warning)
        case .reconnecting:
            connectionPill.isHidden = false
            connectionPill.show(Str.reconnecting, kind: .warning)
        }
        connectionPill.backgroundColor = Palette.mediaScrimStrong
        connectionPill.label.textColor = Palette.warning
        holdBanner.isHidden = !model.isOnHold
    }

    private func renderBanner() {
        let alone = model.peopleCount <= 1 && model.startedAt != nil
        inviteBanner.isHidden = !alone || inviteBannerDismissed
        updateTitleAccessibility()
    }

    private func updateTitleAccessibility() {
        titlePill.accessibilityLabel = "\(Str.meetingDetails): \(model.meetingTitle), \(MeetingClock.format(seconds: model.elapsedSeconds))"
    }

    // MARK: Dock auto-hide (phones)

    private func dockTapped(_ action: () -> Void) {
        action()
        scheduleAutoHide()
    }

    private var autoHideAllowed: Bool {
        phoneLayout && presentedViewController == nil && !UIAccessibility.isVoiceOverRunning && !panelOpen
    }

    /// The dock never hides while a panel is open.
    private var panelOpen: Bool { !panelHost.open.isEmpty }

    private func scheduleAutoHide() {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            if self.autoHideAllowed { self.setDockHidden(true) } else { self.scheduleAutoHide() }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }

    private func toggleDock() {
        setDockHidden(!dockHidden)
        if !dockHidden { scheduleAutoHide() }
    }

    private func setDockHidden(_ hidden: Bool) {
        guard hidden != dockHidden else { return }
        dockHidden = hidden
        view.layoutIfNeeded()
        dockBottom?.constant = hidden ? dock.bounds.height : 0
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.2) {
            self.titlePill.alpha = hidden ? 0 : 1
            self.view.layoutIfNeeded()
            self.stage.bottomInset = hidden ? 0 : self.dock.bounds.height
            self.stage.layoutIfNeeded()
        }
        setNeedsUpdateOfHomeIndicatorAutoHidden()
    }

    // MARK: Menus

    private func openShareMenu() {
        if model.screenShareModel.inAppCaptureModel.isSharing {
            model.screenShareModel.stopLocalSharing()
            model.screenShareModel.broadcastCaptureModel.isBlocked = model.contentDisabled
            renderDock()
            return
        }
        if broadcastSharing {
            // The system broadcast sheet offers Stop Broadcast.
            startBroadcast()
            return
        }
        if model.contentSharesFull {
            model.toast(Str.contentShareRefused)
            return
        }
        #if targetEnvironment(simulator)
        let deviceOnly = false
        #else
        let deviceOnly = true
        #endif
        let items: [SheetItem] = [
            SheetItem.action(SheetAction(Str.shareThisApp, detail: deviceOnly ? Str.shareThisAppDescription : Str.shareUnavailableSimulator,
                                         icon: Icon.phone(), enabled: deviceOnly, identifier: "menuShareApp") { [weak self] in
                    guard let self = self else { return }
                    self.model.screenShareModel.inAppCaptureModel.isSharing = true
                    self.renderDock()
                }),
            SheetItem.action(SheetAction(Str.shareDeviceScreen, detail: deviceOnly ? Str.shareDeviceScreenDescription : Str.shareUnavailableSimulator,
                                         icon: Icon.broadcast(), enabled: deviceOnly && broadcastPicker != nil,
                                         identifier: "menuShareScreen") { [weak self] in
                    self?.startBroadcast()
                }),
            .separator,
            videoClipItem(),
        ]
        SheetViewController.present(from: self, title: Str.share, items: items)
    }

    /// Checkable; while you share it applies to the next share.
    private func videoClipItem() -> SheetItem {
        SheetItem.action(SheetAction(Str.optimizeForVideoClip, detail: OptimizeForVideoClip.detail(sharing: isSharing),
                                     icon: Icon.film(), checked: config.bool(.optimizeForVideoClip), keepOpen: true,
                                     identifier: "menuOptimizeForVideoClip") { [weak self] in
            guard let self = self else { return }
            self.config.set(.optimizeForVideoClip, bool: !self.config.bool(.optimizeForVideoClip))
        })
    }

    /// The broadcast must start from `RPSystemBroadcastPickerView`; tap its button for the user.
    private func startBroadcast() {
        let buttons = broadcastPicker?.subviews.compactMap { $0 as? UIButton } ?? []
        guard !buttons.isEmpty else {
            model.logger.error(msg: "[DEMO] The broadcast picker has no button to tap")
            ToastCenter.shared.show(Str.screenShareUnavailable)
            return
        }
        model.screenShareModel.broadcastCaptureModel.isBlocked = false
        for button in buttons {
            button.sendActions(for: .touchUpInside)
        }
    }

    /// Meeting, Layout and View groups, then settings and developer rows, End meeting for everyone last.
    private func openMoreMenu() {
        var items: [SheetItem] = [.header(Str.meetingSection)]
        items.append(SheetItem.action(SheetAction(Str.meetingDetails, icon: Icon.info(), identifier: "menuMeetingDetails") { [weak self] in
            self?.showMeetingDetails()
        }))
        if model.audioDevicesOption.speaker {
            items.append(SheetItem.action(SheetAction(Str.audioOptions, icon: Icon.mic(16)) { [weak self] in self?.openAudioOptions() }))
        }
        if phoneLayout {
            items.append(moreShareItem())
        }
        if isSharing {
            items.append(videoClipItem())
        }
        if !model.videoDisabled {
            items.append(SheetItem.action(SheetAction(Str.cameraOptions, icon: Icon.video(16)) { [weak self] in
                self?.openCameraOptions()
            }))
            let kbps = model.videoModel.maxBitRateKbps
            items.append(SheetItem.action(SheetAction(Str.videoConfiguration,
                                                      detail: kbps > 0 ? Str.videoMaxBitrateValue(kbps) : Str.videoMaxBitrateDefault,
                                                      icon: Icon.sliders(), identifier: "menuVideoConfiguration") { [weak self] in
                self?.openVideoConfiguration()
            }))
        }
        if model.isReplica {
            items.append(SheetItem.action(SheetAction(model.isPromoted ? Str.demote : Str.promote, icon: Icon.crown()) { [weak self] in
                self?.model.togglePromotion()
            }))
        }
        items.append(contentsOf: moreFeatureItems())
        items.append(contentsOf: moreCaptionItems())
        items.append(.separator)
        items.append(.header(Str.layout))
        let layouts: [(StageLayout, String, String, UIImage?)] = [
            (.speaker, Str.layoutSpeaker, Str.layoutSpeakerDescription, Icon.layoutTop()),
            (.gallery, Str.layoutGallery, Str.layoutGalleryDescription, Icon.layoutGrid()),
            (.spotlight, Str.layoutSpotlight, Str.layoutSpotlightDescription, Icon.focus()),
        ]
        for (layout, title, detail, icon) in layouts {
            items.append(SheetItem.action(SheetAction(title, detail: detail, icon: icon, checked: model.layout == layout,
                                                      identifier: "menuLayout\(layout.rawValue)") { [weak self] in
                self?.model.layout = layout
            }))
        }
        items.append(.separator)
        items.append(.header(Str.viewSection))
        items.append(contentsOf: moreViewItems())
        items.append(.separator)
        items.append(contentsOf: moreSettingsItems())
        items.append(SheetItem.action(SheetAction(Str.developerOptions, icon: Icon.code(), checked: config.bool(.developerMode)) { [weak self] in
            guard let self = self else { return }
            self.config.set(.developerMode, bool: !self.config.bool(.developerMode))
        }))
        items.append(contentsOf: moreDeveloperItems())
        items.append(.separator)
        items.append(SheetItem.action(SheetAction(Str.endMeetingForEveryone, icon: Icon.phoneOff(16), destructive: true,
                                                  identifier: "menuEndMeeting") { [weak self] in
            self?.confirmLeave(endForm: true)
        }))
        SheetViewController.present(from: self, title: nil, items: items) { [weak self] in self?.scheduleAutoHide() }
    }

    /// Phones: "Share screen" opens the in-app / device choice; "Stop sharing" while sharing.
    private func moreShareItem() -> SheetItem {
        let sharing = isSharing
        return SheetItem.action(SheetAction(sharing ? Str.stopSharing : Str.shareScreen,
                                            icon: sharing ? Icon.screenShareOff(16) : Icon.screenShare(16),
                                            enabled: sharing || (!model.contentDisabled && !model.replicaDemoted),
                                            identifier: "menuShare") { [weak self] in
            self?.openShareMenu()
        })
    }

    /// "Transcript" is in More while transcription runs.
    private func moreFeatureItems() -> [SheetItem] {
        guard model.transcriptionActive else { return [] }
        return [SheetItem.action(SheetAction(Str.transcript, icon: Icon.captions(), checked: panelHost.isOpen(.transcript),
                                             identifier: "menuTranscript") { [weak self] in
            self?.togglePanel(.transcript)
        })]
    }

    /// Developer mode: the media metrics charts.
    private func moreDeveloperItems() -> [SheetItem] {
        guard config.bool(.developerMode) else { return [] }
        let open = panelHost.isOpen(.metrics)
        return [SheetItem.action(SheetAction(open ? Str.hideMediaMetrics : Str.showMediaMetrics, icon: Icon.activity(),
                                             identifier: "menuMediaMetrics") { [weak self] in
            self?.togglePanel(.metrics)
        })]
    }

    /// "Start live captions" while transcription is off; then "Show captions" toggles them here only.
    private func moreCaptionItems() -> [SheetItem] {
        guard model.transcriptionActive else {
            return [SheetItem.action(SheetAction(Str.startLiveCaptions, detail: Str.startLiveCaptionsDescription, icon: Icon.captions(),
                                                 enabled: !model.captionsStarting, identifier: "menuShowCaptions") { [weak self] in
                self?.toggleCaptions()
            })]
        }
        return [
            SheetItem.action(SheetAction(Str.showCaptions, icon: Icon.captions(), checked: model.captionsVisible,
                                         identifier: "menuShowCaptions") { [weak self] in
                self?.toggleCaptions()
            }),
            SheetItem.action(SheetAction(Str.stopTranscriptionForEveryone, icon: Icon.captionsOff(),
                                         identifier: "menuStopTranscription") { [weak self] in
                self?.model.stopTranscription()
            }),
        ]
    }

    private func moreViewItems() -> [SheetItem] {
        let incomingOff = model.incomingVideoPaused
        return [
            SheetItem.action(SheetAction(model.selfViewHidden ? Str.showSelfView : Str.hideSelfView,
                                         icon: model.selfViewHidden ? Icon.eye() : Icon.eyeOff()) { [weak self] in
                self?.model.selfViewHidden.toggle()
            }),
            SheetItem.action(SheetAction(Str.videoOnlyStage, icon: Icon.video(16), checked: config.bool(.videoOnlyStage)) { [weak self] in
                guard let self = self else { return }
                self.config.set(.videoOnlyStage, bool: !self.config.bool(.videoOnlyStage))
            }),
            SheetItem.action(SheetAction(incomingOff ? Str.turnOnIncomingVideo : Str.turnOffIncomingVideo,
                                         icon: incomingOff ? Icon.video(16) : Icon.videoOff(16),
                                         identifier: "menuIncomingVideo") { [weak self] in
                guard let self = self else { return }
                if self.model.incomingVideoPaused {
                    self.model.turnOnIncomingVideo()
                } else {
                    self.model.turnOffIncomingVideo()
                }
            }),
        ]
    }

    private func moreSettingsItems() -> [SheetItem] {
        [SheetItem.action(SheetAction(Str.openDemoSettings, icon: Icon.settings(16), identifier: "menuOpenSettings") { [weak self] in
            guard let self = self else { return }
            MeetingModule.shared().presentSettings(from: self, meeting: self.model)
        })]
    }

    /// Starts transcription when it is not running; otherwise shows or hides captions here only.
    private func toggleCaptions() {
        if model.captionsVisible {
            model.hideCaptions()
            return
        }
        model.startCaptions { [weak self] in
            guard let self = self else { return }
            MeetingModule.shared().presentSettings(from: self, tab: .captions, meeting: self.model)
        }
        if !model.recentCaptions.isEmpty {
            captionsBar.show(model.recentCaptions, size: config.string(.captionsSize))
        }
    }

    /// The current microphone and noise suppression, speaker routes and "Mute incoming audio".
    private func openAudioOptions() {
        let microphone = model.microphoneRow
        var items: [SheetItem] = [
            .header(Str.microphone),
            .info(microphone.title, detail: microphone.detail, icon: Icon.mic(16), identifier: "menuMicrophoneInput"),
        ]
        if model.hasMicrophone {
            items.append(SheetItem.action(SheetAction(Str.noiseSuppression, detail: Str.noiseSuppressionDescription, icon: Icon.audioLines(),
                                                      checked: config.bool(.noiseSuppression), keepOpen: true) { [weak self] in
                guard let self = self else { return }
                self.config.set(.noiseSuppression, bool: !self.config.bool(.noiseSuppression))
            }))
        }
        items.append(.separator)
        items.append(.header(Str.speaker))
        items.append(contentsOf: DeviceMenu.speakers(model) {})
        items.append(SheetItem.action(SheetAction(Str.muteIncomingAudio, icon: Icon.volumeOff(), checked: model.isPlaybackMuted,
                                                  keepOpen: true) { [weak self] in
            self?.model.togglePlaybackMute()
        }))
        SheetViewController.present(from: self, title: Str.audioOptions, items: items)
    }

    private func openCameraOptions() {
        var items = DeviceMenu.cameras(model.videoModel) { [weak self] device in
            self?.config.remember(VideoModel.rememberedCameraKey, device.type.description)
            self?.stage.render()
        }
        items.append(.separator)
        items.append(SheetItem.action(SheetAction(Str.applyBackgroundEffects, icon: Icon.sparkles(16)) { [weak self] in
            self?.openBackgroundSettings()
        }))
        SheetViewController.present(from: self, title: Str.camera, items: items)
    }

    /// Your video's max bitrate, as in the old demos; Apply restarts your video with it when it is on.
    private func openVideoConfiguration() {
        let field = DemoTextField()
        let current = model.videoModel.maxBitRateKbps
        field.text = current > 0 ? String(current) : ""
        field.setMutedPlaceholder(Str.videoMaxBitrateDefault)
        field.keyboardType = .numberPad
        field.accessibilityLabel = Str.videoMaxBitrate
        field.accessibilityIdentifier = "editVideoMaxBitrate"
        let bar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        bar.items = [UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
                     UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak field] _ in
                         field?.resignFirstResponder()
                     })]
        field.inputAccessoryView = bar
        let label = UILabel.make(Str.videoMaxBitrate, font: Fonts.fieldLabel, color: Palette.textMuted)
        label.isAccessibilityElement = false
        let content = UIStackView(arrangedSubviews: [label, field])
        content.axis = .vertical
        content.spacing = 6
        let dialog = DialogViewController(title: Str.videoConfiguration, body: nil, content: content, buttons: [
            DialogButton(title: Str.cancel, style: .ghost),
            DialogButton(title: Str.apply, style: .primary, identifier: "buttonApplyVideoConfiguration") { [weak self] in
                guard let self = self else { return }
                guard let kbps = VideoMaxBitrate.parse(field.text ?? "") else {
                    ToastCenter.shared.show(Str.videoMaxBitrateInvalid)
                    return
                }
                self.model.videoModel.maxBitRateKbps = kbps
            },
        ])
        topmostPresented().present(dialog, animated: true)
    }

    private func openBackgroundSettings() {
        MeetingModule.shared().presentSettings(from: self, tab: .video, meeting: model)
    }

    private func openTileMenu(_ attendeeId: String) {
        var items: [SheetItem] = []
        if attendeeId == model.localAttendeeId {
            // Only the front camera is mirrored.
            if model.videoModel.isFrontCamera {
                let mirrored = config.bool(.mirrorSelfView)
                items.append(SheetItem.action(SheetAction(mirrored ? Str.stopMirroring : Str.mirrorMyVideo, icon: Icon.flip()) { [weak self] in
                    self?.config.set(.mirrorSelfView, bool: !mirrored)
                }))
            }
            items.append(SheetItem.action(SheetAction(Str.hideSelfView, icon: Icon.eyeOff()) { [weak self] in
                self?.model.selfViewHidden = true
            }))
        } else {
            let pinned = model.pinned == attendeeId
            items.append(SheetItem.action(SheetAction(pinned ? Str.unpin : Str.pinToStage, icon: pinned ? Icon.pinOff() : Icon.pin(),
                                                      identifier: "menuPin") { [weak self] in
                self?.model.togglePin(attendeeId)
            }))
            let paused = model.isPaused(attendeeId)
            items.append(SheetItem.action(SheetAction(paused ? Str.resumeVideo : Str.pauseVideo, icon: paused ? Icon.play() : Icon.pause()) { [weak self] in
                self?.model.togglePause(attendeeId)
            }))
            if !AttendeeLook.isContent(attendeeId: attendeeId) {
                let subscription = model.tileSubscription(attendeeId)
                items.append(.separator)
                items.append(SheetItem.action(SheetAction(Str.videoResolution, detail: subscription.resolution.label, icon: Icon.focus(),
                                                          identifier: "menuTileResolution") { [weak self] in
                    self?.openTileResolutionMenu(attendeeId)
                }))
                items.append(SheetItem.action(SheetAction(Str.videoPriority, detail: subscription.priority.label, icon: Icon.listNumber(),
                                                          identifier: "menuTilePriority") { [weak self] in
                    self?.openTilePriorityMenu(attendeeId)
                }))
            }
        }
        SheetViewController.present(from: self, title: model.name(of: attendeeId), items: items)
    }

    private func openTileResolutionMenu(_ attendeeId: String) {
        let current = model.tileSubscription(attendeeId).resolution
        let items: [SheetItem] = [.note(Str.videoResolutionNote)] + TileVideoResolution.allCases.map { resolution in
            SheetItem.action(SheetAction(resolution.label, checked: resolution == current,
                                         identifier: "menuTileResolution\(resolution.label)") { [weak self] in
                self?.model.chooseTileVideo(attendeeId, resolution: resolution)
            })
        }
        SheetViewController.present(from: self, title: Str.videoResolution, items: items)
    }

    private func openTilePriorityMenu(_ attendeeId: String) {
        let current = model.tileSubscription(attendeeId).priority
        let items: [SheetItem] = [.note(Str.videoPriorityNote)] + TileVideoPriority.allCases.map { priority in
            SheetItem.action(SheetAction(priority.label, checked: priority == current,
                                         identifier: "menuTilePriority\(priority.label)") { [weak self] in
                self?.model.chooseTileVideo(attendeeId, priority: priority)
            })
        }
        SheetViewController.present(from: self, title: Str.videoPriority, items: items)
    }

    // MARK: Dialogs

    private func confirmLeave(endForm: Bool) {
        let dialog: DialogViewController
        if endForm {
            dialog = DialogViewController(title: Str.endTitle, body: Str.endBody, buttons: [
                DialogButton(title: Str.cancel, style: .ghost),
                DialogButton(title: Str.endForEveryone, style: .danger, identifier: "buttonEndConfirm") { [weak self] in
                    Haptics.warning()
                    self?.model.endForEveryone()
                },
            ])
        } else {
            dialog = DialogViewController(title: Str.leaveTitle, body: Str.leaveBody, buttons: [
                DialogButton(title: Str.cancel, style: .ghost),
                DialogButton(title: Str.endForEveryone, style: .ghostDanger, identifier: "buttonEndConfirm") { [weak self] in
                    self?.confirmLeave(endForm: true)
                },
                DialogButton(title: Str.leave, style: .danger, identifier: "buttonLeaveConfirm") { [weak self] in
                    Haptics.warning()
                    self?.model.leave()
                },
            ])
        }
        topmostPresented().present(dialog, animated: true)
    }

    var joinLink: String {
        config.shareLink(base: model.api.baseUrl)
    }

    private func showMeetingDetails() {
        let grid = UIStackView()
        grid.axis = .vertical
        grid.spacing = 8
        func row(_ name: String, _ value: String, mono: Bool = false) {
            let key = UILabel.make(name, font: Fonts.small, color: Palette.textMuted)
            let text = UILabel.make(value, font: mono ? Fonts.mono(12) : Fonts.body(14), lines: 0)
            text.lineBreakMode = .byCharWrapping
            let stack = UIStackView(arrangedSubviews: [key, text])
            stack.axis = .vertical
            stack.spacing = 2
            grid.addArrangedSubview(stack)
        }
        row(Str.title, model.meetingTitle)
        let regionName = DemoRegions.displayName(model.mediaRegion)
        row(Str.mediaRegion, regionName == model.mediaRegion ? regionName : Str.regionWithCode(regionName, model.mediaRegion))
        if config.bool(.developerMode) {
            row(Str.meetingId, model.chimeMeetingId, mono: true)
            row(Str.yourAttendeeId, model.localAttendeeId, mono: true)
        }
        row(Str.joinLink, joinLink, mono: true)
        let dialog = DialogViewController(title: Str.meetingDetails, body: nil, content: grid, buttons: [
            DialogButton(title: Str.close, style: .ghost),
            DialogButton(title: Str.copyJoinLink, style: .ghost, identifier: "buttonCopyJoinLink") { [weak self] in
                self?.copyJoinLink()
            },
            DialogButton(title: Str.shareJoinLink, style: .primary, identifier: "buttonShareJoinLink") { [weak self] in
                self?.shareJoinLink(from: nil)
            },
        ])
        topmostPresented().present(dialog, animated: true)
    }

    func copyJoinLink() {
        UIPasteboard.general.string = joinLink
        ToastCenter.shared.show(Str.joinLinkCopied, durationMs: 2500)
    }

    /// The system share sheet for the join link; on iPad it points at `source`, else the screen centre.
    func shareJoinLink(from source: UIView?) {
        let item: Any = URL(string: joinLink) ?? joinLink
        let activity = UIActivityViewController(activityItems: [item], applicationActivities: nil)
        if let popover = activity.popoverPresentationController {
            if let source = source, source.window != nil {
                popover.sourceView = source
                popover.sourceRect = source.bounds
            } else {
                popover.sourceView = view
                popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 0, height: 0)
                popover.permittedArrowDirections = []
            }
        }
        topmostPresented().present(activity, animated: true)
    }

    // MARK: Picture in picture (iOS 15+, see `MeetingPictureInPicture`)

    private func setUpPictureInPicture() {
        guard #available(iOS 15.0, *), let pip = MeetingPictureInPicture(sourceView: stage, ownAttendeeId: model.localAttendeeId) else {
            return
        }
        pip.onChange = { [weak self] active, remoteAttendeeId in
            self?.model.pictureInPictureAttendee = remoteAttendeeId
            self?.model.pictureInPictureActive = active
        }
        model.pictureInPictureAvailable = true
        pictureInPicture = pip
        updatePictureInPicture()
    }

    @objc private func appBecameActive() {
        guard #available(iOS 15.0, *) else { return }
        (pictureInPicture as? MeetingPictureInPicture)?.close()
    }

    private func updatePictureInPicture() {
        guard #available(iOS 15.0, *), let pip = pictureInPicture as? MeetingPictureInPicture else { return }
        let remote = stage.pictureInPictureSource(preferring: pip.isActive ? pip.remoteAttendeeId : nil)
        let mine = stage.pictureInPictureSelf().map {
            PictureInPictureVideo(attendeeId: model.localAttendeeId, tee: $0,
                                  mirrored: model.videoModel.isFrontCamera && config.bool(.mirrorSelfView))
        }
        if let remote = remote {
            pip.show(main: PictureInPictureVideo(attendeeId: remote.attendeeId, tee: remote.tee, mirrored: false), inset: mine)
        } else {
            pip.show(main: mine, inset: nil)
        }
    }

    // MARK: Keyboard shortcuts (iPad)

    override var canBecomeFirstResponder: Bool { true }

    override var keyCommands: [UIKeyCommand]? {
        var commands = [
            shortcut("a", [.command, .shift], #selector(shortcutMute), Str.keyMute),
            shortcut("v", [.command, .shift], #selector(shortcutVideo), Str.keyVideo),
            shortcut("p", [.command, .shift], #selector(shortcutPeople), Str.keyPeople),
            shortcut("c", [.command, .shift], #selector(shortcutChat), Str.keyChat),
            shortcut("w", [.command], #selector(shortcutLeave), Str.keyLeave),
        ]
        if !panelHost.open.isEmpty {
            commands.append(shortcut(UIKeyCommand.inputEscape, [], #selector(shortcutClosePanel), Str.keyClosePanel))
        }
        return commands
    }

    private func shortcut(_ input: String, _ flags: UIKeyModifierFlags, _ action: Selector, _ title: String) -> UIKeyCommand {
        let command = UIKeyCommand(input: input, modifierFlags: flags, action: action)
        command.title = title
        command.discoverabilityTitle = title
        return command
    }

    @objc private func shortcutMute() { toggleMute() }
    @objc private func shortcutVideo() { toggleCamera() }
    @objc private func shortcutPeople() { dockTapped { togglePanel(.people) } }
    @objc private func shortcutChat() { dockTapped { togglePanel(.chat) } }
    @objc private func shortcutLeave() { confirmLeave(endForm: false) }
    @objc private func shortcutClosePanel() { panelHost.closeAll() }
}

/// A dock button (44 x 44 icon-only on phones): device off = danger tint,
/// feature on = accent tint, optional badge and background-effect dot.
final class DockButton: UIControl {
    enum Kind { case device, feature, plain, danger }
    private let kind: Kind
    private let iconView = UIImageView()
    private(set) var micLevel: MicLevelIcon?
    let badge = BadgeLabel()
    private let dot = UIView()
    private var on = true
    private var spokenBadge: String?

    init(kind: Kind) {
        self.kind = kind
        super.init(frame: .zero)
        layer.cornerRadius = Metrics.radiusM
        iconView.contentMode = .center
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)
        iconView.pinEdges(to: self)
        badge.isUserInteractionEnabled = false
        addSubview(badge)
        dot.backgroundColor = Palette.accent
        dot.layer.cornerRadius = 3.5
        dot.isHidden = true
        dot.isUserInteractionEnabled = false
        addSubview(dot)
        translatesAutoresizingMaskIntoConstraints = false
        dot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 44),
            heightAnchor.constraint(equalToConstant: 44),
            badge.topAnchor.constraint(equalTo: topAnchor, constant: -2),
            badge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 4),
            dot.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            dot.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            dot.widthAnchor.constraint(equalToConstant: 7),
            dot.heightAnchor.constraint(equalToConstant: 7),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isHighlighted: Bool { didSet { applyColors() } }
    override var isEnabled: Bool {
        didSet {
            alpha = isEnabled ? 1 : 0.4
            accessibilityTraits = isEnabled ? .button : [.button, .notEnabled]
        }
    }

    func useMicLevelIcon() {
        let icon = MicLevelIcon(size: 22)
        addSubview(icon)
        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        micLevel = icon
    }

    /// `image` nil keeps the live mic-level icon (mic button only).
    func setIcon(_ image: UIImage?, label: String) {
        iconView.image = image?.withRenderingMode(.alwaysTemplate)
        iconView.isHidden = image == nil
        micLevel?.isHidden = image != nil
        accessibilityLabel = label
    }

    func render(on: Bool, enabled: Bool) {
        self.on = on
        isEnabled = enabled
        updateValue()
        applyColors()
    }

    /// The badge count, also read by VoiceOver after the on / off state ("on, 5 people").
    func setBadge(_ count: Int, spoken: String) {
        badge.setCount(count)
        spokenBadge = count > 0 ? spoken : nil
        updateValue()
    }

    private func updateValue() {
        let parts = [kind == .feature ? (on ? Str.stateOn : Str.stateOff) : nil, spokenBadge].compactMap { $0 }
        accessibilityValue = parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    func showDot(_ visible: Bool, color: UIColor = Palette.accent) {
        dot.isHidden = !visible
        dot.backgroundColor = color
    }

    private func applyColors() {
        var background: UIColor = isHighlighted ? Palette.surfaceHover : .clear
        var tint = Palette.text
        switch kind {
        case .device where !on:
            background = Palette.dangerTint
            tint = Palette.danger
        case .feature where on:
            background = Palette.accentTint
            tint = Palette.accent
        case .danger:
            background = isHighlighted ? Palette.dangerStronger : Palette.dangerStrong
            tint = .white
        default:
            break
        }
        backgroundColor = background
        iconView.tintColor = tint
        micLevel?.outlineTint = tint
    }
}
