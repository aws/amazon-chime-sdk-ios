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

/// The meeting screen in its phone form (spec 3, `<=600px` column): floating header pills, the stage,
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
    private lazy var panelHost = PanelHost(sheet: isCompact)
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
    private let banner = UIView()
    private let bannerLabel = UILabel()
    private let holdBanner = UIView()
    private var bannerDismissed = false
    private var dockHidden = false
    private var hideWork: DispatchWorkItem?
    private var dockBottom: NSLayoutConstraint?
    private var sheetTop: NSLayoutConstraint?
    private var panelAboveKeyboard: NSLayoutConstraint?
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

    override var preferredStatusBarStyle: UIStatusBarStyle { .default }
    override var prefersHomeIndicatorAutoHidden: Bool { dockHidden }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Palette.bg
        UIApplication.shared.isIdleTimerDisabled = true
        buildStage()
        buildHeader()
        buildBanners()
        buildDock()
        buildPanels()
        buildBroadcastPicker()
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)),
                                               name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        model.onEvent = { [weak self] event in self?.handle(event) }
        configToken = config.addListener { [weak self] key in self?.configChanged(key) }
        stage.model = model
        stage.showAttendeeIds = config.bool(.developerMode)
        stage.onTileMenu = { [weak self] id in self?.openTileMenu(id) }
        stage.onEmptyTap = { [weak self] in self?.toggleDock() }
        renderAll()
        scheduleAutoHide()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        UIApplication.shared.isIdleTimerDisabled = false
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        stage.bottomInset = dockHidden ? 0 : dock.bounds.height
    }

    private var isCompact: Bool { traitCollection.horizontalSizeClass == .compact }

    // MARK: Layout

    /// Edge to edge, under the status bar and the home indicator; the dock floats over its bottom edge.
    private func buildStage() {
        view.addSubview(stage)
        stage.pinEdges(to: view)
        stage.accessibilityIdentifier = "stage"
    }

    private func buildHeader() {
        // Title + timer pill (tap = Meeting details) and the weak / reconnecting pill float over the stage.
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
            connectionPill.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            connectionPill.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -8),
        ])
    }

    private func buildBanners() {
        // "You're the only one here." + Copy link + dismiss.
        banner.backgroundColor = Palette.bgElevated
        banner.layer.cornerRadius = Metrics.radiusL
        banner.layer.borderWidth = 1
        banner.layer.borderColor = Palette.border.resolvedColor(with: traitCollection).cgColor
        bannerLabel.attributedText = NSAttributedString(string: Str.onlyOneHere,
                                                        attributes: [.font: Fonts.body(13, .semibold),
                                                                     .foregroundColor: Palette.text])
        let copy = DemoButton(Str.copyLink, style: .primary, small: true, icon: Icon.copy(12))
        copy.accessibilityIdentifier = "buttonInviteCopyLink"
        copy.addAction(UIAction { [weak self] _ in self?.copyJoinLink() }, for: .touchUpInside)
        let close = IconButton(Icon.close(12), label: Str.dismiss, size: 28, tint: Palette.textMuted)
        close.addAction(UIAction { [weak self] _ in
            self?.bannerDismissed = true
            self?.renderBanner()
        }, for: .touchUpInside)
        let row = UIStackView(arrangedSubviews: [bannerLabel, copy, close])
        row.spacing = Metrics.space3
        row.alignment = .center
        banner.addSubview(row)
        row.pinEdges(to: banner, insets: UIEdgeInsets(top: 6, left: 14, bottom: 6, right: 6))
        view.addSubview(banner)
        banner.translatesAutoresizingMaskIntoConstraints = false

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
            banner.topAnchor.constraint(equalTo: titlePill.bottomAnchor, constant: 8),
            banner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            banner.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 8),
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
        micButton.addAction(UIAction { [weak self] _ in self?.dockTapped { self?.model.toggleMute() } }, for: .touchUpInside)
        cameraButton.accessibilityIdentifier = "buttonCamera"
        cameraButton.addAction(UIAction { [weak self] _ in self?.dockTapped { self?.model.toggleCamera() } }, for: .touchUpInside)
        shareButton.accessibilityIdentifier = "buttonShare"
        shareButton.addAction(UIAction { [weak self] _ in self?.dockTapped { self?.openShareMenu() } }, for: .touchUpInside)
        moreButton.accessibilityIdentifier = "buttonMore"
        moreButton.setIcon(Icon.ellipsis(22), label: Str.more)
        moreButton.addAction(UIAction { [weak self] _ in self?.dockTapped { self?.openMoreMenu() } }, for: .touchUpInside)
        leaveButton.accessibilityIdentifier = "buttonLeave"
        leaveButton.setIcon(Icon.logOut(20), label: Str.leave)
        leaveButton.addAction(UIAction { [weak self] _ in self?.dockTapped { self?.confirmLeave(endForm: false) } },
                              for: .touchUpInside)
        for button in dockButtons() {
            dockStack.addArrangedSubview(button)
        }
    }

    /// Phones: Mic, Camera, People, Chat, More, Leave (Share is in More). Tablets keep Share after Camera.
    private func dockButtons() -> [UIView] {
        peopleButton.accessibilityIdentifier = "buttonPeople"
        peopleButton.setIcon(Icon.users(22), label: Str.people)
        peopleButton.addAction(UIAction { [weak self] _ in self?.dockTapped { self?.togglePanel(.people) } }, for: .touchUpInside)
        chatButton.accessibilityIdentifier = "buttonChat"
        chatButton.setIcon(Icon.chat(22), label: Str.chat)
        chatButton.badge.backgroundColor = Palette.accentStrong
        chatButton.badge.textColor = .white
        chatButton.addAction(UIAction { [weak self] _ in self?.dockTapped { self?.togglePanel(.chat) } }, for: .touchUpInside)
        let share: [UIView] = isCompact ? [] : [shareButton]
        return [micButton, cameraButton] + share + [peopleButton, chatButton, moreButton, leaveButton]
    }

    /// Phones: a bottom sheet over the lower two thirds, above the dock, over a backdrop that dims the
    /// rest of the screen. Tablets: a 340 pt card on the right above the dock.
    private func buildPanels() {
        panelHost.register(.people, peoplePanel)
        panelHost.register(.chat, chatPanel)
        panelHost.register(.transcript, transcriptPanel)
        panelHost.register(.metrics, metricsPanel)
        panelHost.onChange = { [weak self] in self?.panelsChanged() }
        view.insertSubview(panelHost, belowSubview: dock)
        panelHost.translatesAutoresizingMaskIntoConstraints = false
        let aboveKeyboard = panelHost.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor)
        panelAboveKeyboard = aboveKeyboard
        let low = panelHost.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        low.priority = .defaultHigh
        var constraints = [
            panelHost.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            panelHost.topAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.topAnchor),
            panelHost.bottomAnchor.constraint(lessThanOrEqualTo: dock.topAnchor),
            aboveKeyboard, low,
        ]
        if panelHost.isSheet {
            let topThird = UILayoutGuide()
            view.addLayoutGuide(topThird)
            let top = panelHost.topAnchor.constraint(equalTo: topThird.bottomAnchor)
            top.priority = UILayoutPriority(999)
            sheetTop = top
            constraints += [
                topThird.topAnchor.constraint(equalTo: view.topAnchor),
                topThird.heightAnchor.constraint(equalTo: view.heightAnchor, multiplier: 1.0 / 3),
                panelHost.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
                top,
            ]
        } else {
            constraints += [
                panelHost.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
                panelHost.widthAnchor.constraint(equalToConstant: 340),
            ]
        }
        NSLayoutConstraint.activate(constraints)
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
        if panelHost.isSheet {
            view.insertSubview(panelHost.backdrop, belowSubview: panelHost)
            panelHost.backdrop.pinEdges(to: view)
        }
    }

    /// Chat: the panel's bottom moves to the keyboard's top. The sheet's top stays a third down unless
    /// that leaves under 200 pt above the keyboard; then it rises just enough, never under the status bar.
    @objc private func keyboardChanged(_ notification: Notification) {
        guard let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let overlap = max(0, view.bounds.maxY - view.convert(frame, from: nil).minY)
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
        let muted = model.isMuted
        micButton.setState(on: !muted, enabled: !model.replicaDemoted)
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
        cameraButton.setState(on: videoOn, enabled: !model.videoDisabled && !model.replicaDemoted)
        cameraButton.showDot(effectOn)
        let sharing = isSharing
        shareButton.setIcon(sharing ? Icon.screenShareOff(22) : Icon.screenShare(22), label: sharing ? Str.stopShare : Str.share)
        shareButton.setState(on: sharing, enabled: !model.contentDisabled && !model.replicaDemoted)
        peopleButton.setState(on: panelHost.isOpen(.people), enabled: true)
        peopleButton.badge.setCount(model.peopleCount)
        chatButton.setState(on: panelHost.isOpen(.chat), enabled: true)
        chatButton.badge.setCount(model.unreadChat)
        holdBanner.isHidden = !model.isOnHold
    }

    private var isSharing: Bool {
        model.screenShareModel.inAppCaptureModel.isSharing || broadcastSharing
    }

    /// Your broadcast extension's content attendee is in the roster.
    private var broadcastSharing: Bool {
        model.roster.keys.contains { AttendeeLook.isContent(attendeeId: $0) && model.isSelf($0) }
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
        banner.isHidden = !alone || bannerDismissed
        titlePill.accessibilityLabel = "\(Str.meetingDetails): \(model.meetingTitle), \(MeetingClock.format(seconds: model.elapsedSeconds))"
    }

    // MARK: Dock auto-hide (phones)

    private func dockTapped(_ action: () -> Void) {
        action()
        scheduleAutoHide()
    }

    private var autoHideAllowed: Bool {
        isCompact && presentedViewController == nil && !UIAccessibility.isVoiceOverRunning && !panelOpen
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
        ]
        SheetViewController.present(from: self, title: Str.share, items: items)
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
        items.append(SheetItem.action(SheetAction(Str.audioOptions, icon: Icon.mic(16)) { [weak self] in self?.openAudioOptions() }))
        if isCompact {
            items.append(moreShareItem())
        }
        if !model.videoDisabled {
            items.append(SheetItem.action(SheetAction(Str.cameraOptions, icon: Icon.video(16)) { [weak self] in
                self?.openCameraOptions()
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

    /// "Transcript" moves into More on phones while transcription runs.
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
        [SheetItem.action(SheetAction(Str.openSettings2, icon: Icon.settings(16), identifier: "menuOpenSettings") { [weak self] in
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

    /// Speaker routes, noise suppression and "Mute incoming audio" (the mic chevron menu on desktop).
    private func openAudioOptions() {
        var items: [SheetItem] = [.header(Str.speaker)]
        items.append(contentsOf: DeviceMenu.speakers(model) {})
        items.append(.separator)
        items.append(SheetItem.action(SheetAction(Str.noiseSuppression, detail: Str.noiseSuppressionDescription, icon: Icon.audioLines(),
                                                  checked: config.bool(.noiseSuppression), keepOpen: true) { [weak self] in
            guard let self = self else { return }
            self.config.set(.noiseSuppression, bool: !self.config.bool(.noiseSuppression))
        }))
        items.append(SheetItem.action(SheetAction(Str.muteIncomingAudio, icon: Icon.volumeOff(), checked: model.isPlaybackMuted,
                                                  keepOpen: true) { [weak self] in
            self?.model.togglePlaybackMute()
        }))
        SheetViewController.present(from: self, title: Str.microphone, items: items)
    }

    private func openCameraOptions() {
        var items = DeviceMenu.cameras(model.videoModel) { [weak self] _ in self?.stage.render() }
        items.append(.separator)
        items.append(SheetItem.action(SheetAction(Str.applyBackgroundEffects, icon: Icon.sparkles(16)) { [weak self] in
            self?.openBackgroundSettings()
        }))
        SheetViewController.present(from: self, title: Str.camera, items: items)
    }

    private func openBackgroundSettings() {
        MeetingModule.shared().presentSettings(from: self, tab: .video, meeting: model)
    }

    private func openTileMenu(_ attendeeId: String) {
        var items: [SheetItem] = []
        if attendeeId == model.localAttendeeId {
            let mirrored = config.bool(.mirrorSelfView)
            items.append(SheetItem.action(SheetAction(mirrored ? Str.stopMirroring : Str.mirrorMyVideo, icon: Icon.flip()) { [weak self] in
                self?.config.set(.mirrorSelfView, bool: !mirrored)
            }))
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
        }
        SheetViewController.present(from: self, title: model.name(of: attendeeId), items: items)
    }

    // MARK: Dialogs

    private func confirmLeave(endForm: Bool) {
        let dialog: DialogViewController
        if endForm {
            dialog = DialogViewController(title: Str.endTitle, body: Str.endBody, buttons: [
                DialogButton(title: Str.cancel, style: .ghost),
                DialogButton(title: Str.endForEveryone, style: .danger, identifier: "buttonEndConfirm") { [weak self] in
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
        row(Str.mediaRegion, regionName == model.mediaRegion ? regionName : "\(regionName) (\(model.mediaRegion))")
        if config.bool(.developerMode) {
            row(Str.meetingId, model.chimeMeetingId, mono: true)
            row(Str.yourAttendeeId, model.localAttendeeId, mono: true)
        }
        row(Str.joinLink, joinLink, mono: true)
        let dialog = DialogViewController(title: Str.meetingDetails, body: nil, content: grid, buttons: [
            DialogButton(title: Str.close, style: .ghost),
            DialogButton(title: Str.copyJoinLink, style: .primary, identifier: "buttonCopyJoinLink") { [weak self] in
                self?.copyJoinLink()
            },
        ])
        topmostPresented().present(dialog, animated: true)
    }

    func copyJoinLink() {
        UIPasteboard.general.string = joinLink
        ToastCenter.shared.show(Str.joinLinkCopied, durationMs: 2500)
    }
}

/// A dock button (`.dock-button`, 44 x 44 icon-only on phones): device off = danger tint,
/// feature on = accent tint, optional badge and background-effect dot.
final class DockButton: UIControl {
    enum Kind { case device, feature, plain, danger }
    private let kind: Kind
    private let iconView = UIImageView()
    private(set) var micLevel: MicLevelIcon?
    let badge = BadgeLabel()
    private let dot = UIView()
    private var on = true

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

    func setState(on: Bool, enabled: Bool) {
        self.on = on
        isEnabled = enabled
        accessibilityValue = kind == .feature ? (on ? "on" : "off") : nil
        applyColors()
    }

    func showDot(_ visible: Bool) {
        dot.isHidden = !visible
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
