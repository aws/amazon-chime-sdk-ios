//
//  DeviceCheckViewController.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import AmazonChimeSDK
import AVFoundation
import UIKit

/// The device check (`#flow-devices`): camera preview with mic / camera / background toggles, the
/// Microphone, Speaker, Camera and Background effect pickers, device problem lines, and a footer with the
/// connection status, Back and Join now.
final class DeviceCheckViewController: UIViewController {
    private let model: MeetingModel
    private let config: DemoConfig
    var onBack: (() -> Void)?
    var onJoin: ((Bool, Bool) -> Void)?

    private let preview = DefaultVideoRenderView()
    private let previewFrame = UIView()
    private let previewWrap = UIView()
    private let placeholder = UIStackView()
    private let placeholderLabel = UILabel.make(Str.cameraIsOff, font: Fonts.body(14), color: Palette.tileFg, align: .center)
    private let micToggle = RoundToggle()
    private let cameraToggle = RoundToggle()
    private let backgroundToggle = RoundToggle()
    private let backgroundPicker = SelectButton(icon: Icon.sparkles(16), trailingRight: true)
    private let connectionCheck = ConnectionCheck()
    private let connectionLine = UIStackView()
    private let connectionIcon = UIImageView()
    private let connectionSpinner = UIActivityIndicatorView(style: .medium)
    private let connectionLabel = UILabel.make(nil, font: Fonts.small, color: Palette.textMuted, lines: 0)
    private var configToken: UUID?
    private let microphonePicker = SelectButton(icon: Icon.mic(16))
    private let speakerPicker = SelectButton(icon: Icon.volume(16))
    private let cameraPicker = SelectButton(icon: Icon.video(16))
    private let micProblem = ProblemLine()
    private let cameraProblem = ProblemLine()
    private let backButton = DemoButton(Str.back, style: .ghost, large: true)
    private let joinButton = DemoButton(Str.joinNow, style: .primary, large: true)
    private let progress = ProgressStrip()
    private let levelMeter = MicLevelMeter()
    private let micTester = MicTester()
    private var connectionPending = false
    private var connectionCancelled = false
    private let testTone = TestTone()
    private var micOn: Bool
    private var cameraOn: Bool
    private var cameraProblemState: VideoModel.CameraProblem?
    private var joining = false
    private var previewAspect: NSLayoutConstraint?
    private var previewWidthPerHeight: CGFloat = 0

    init(model: MeetingModel, config: DemoConfig) {
        self.model = model
        self.config = config
        micOn = !config.bool(.joinMuted)
        cameraOn = config.bool(.cameraOnAtJoin) && !model.videoDisabled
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
            if key == .backgroundEffect || key == .noiseSuppression { self?.renderToggles() }
        }
        startConnectionCheck()
        model.videoModel.mirrorSelfView = config.bool(.mirrorSelfView)
        model.videoModel.onProblem = { [weak self] problem in self?.cameraProblemChanged(problem) }
        restoreCamera()
        refreshPickers()
        renderToggles()
        if cameraOn { openCamera() } else { showPlaceholder(true) }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopTools()
        if connectionPending {
            connectionCheck.cancel()
            connectionCancelled = true
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Presenting Settings full screen cancelled a check that had not answered yet.
        if connectionCancelled && !joining {
            connectionCancelled = false
            startConnectionCheck()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // The camera's own aspect (portrait on a portrait phone).
        let format = model.videoModel.camera.format
        let ratio = CGFloat(max(format.width, format.height)) / CGFloat(max(1, min(format.width, format.height)))
        let widthPerHeight = view.bounds.height > view.bounds.width ? 1 / ratio : ratio
        guard abs(widthPerHeight - previewWidthPerHeight) > 0.001 else { return }
        previewWidthPerHeight = widthPerHeight
        previewAspect?.isActive = false
        let aspect = previewFrame.widthAnchor.constraint(equalTo: previewFrame.heightAnchor, multiplier: widthPerHeight)
        aspect.isActive = true
        previewAspect = aspect
    }

    // MARK: Layout

    private func buildLayout() {
        let scroll = UIScrollView()
        scroll.alwaysBounceVertical = true
        view.addSubview(scroll)

        let bar = UIView()
        bar.backgroundColor = Palette.bg
        view.addSubview(bar)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        bar.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bar.topAnchor),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        let subtitle = UILabel()
        subtitle.numberOfLines = 0
        subtitle.attributedText = joiningText()

        // Preview with the placeholder and the toggles over it.
        previewFrame.backgroundColor = Palette.tileBg
        previewFrame.layer.cornerRadius = Metrics.radiusL
        previewFrame.clipsToBounds = true
        preview.contentMode = .scaleAspectFill
        preview.accessibilityIdentifier = "Video Preview View"
        previewFrame.addSubview(preview)
        preview.pinEdges(to: previewFrame)
        let placeholderIcon = UIImageView(image: Icon.videoOff(36)?.withRenderingMode(.alwaysTemplate))
        placeholderIcon.tintColor = Palette.tileFg
        placeholderIcon.contentMode = .center
        placeholder.axis = .vertical
        placeholder.spacing = Metrics.space2
        placeholder.addArrangedSubview(placeholderIcon)
        placeholder.addArrangedSubview(placeholderLabel)
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        previewFrame.addSubview(placeholder)
        let toggles = UIStackView(arrangedSubviews: previewToggles())
        toggles.spacing = Metrics.space2
        toggles.translatesAutoresizingMaskIntoConstraints = false
        previewFrame.addSubview(toggles)
        // The preview takes the height the column leaves (all four device rows on screen), between 160 pt
        // and its full-width size capped at half the screen; it narrows to keep its aspect.
        previewWrap.addSubview(previewFrame)
        previewFrame.translatesAutoresizingMaskIntoConstraints = false
        let fullWidth = previewFrame.widthAnchor.constraint(equalTo: previewWrap.widthAnchor)
        fullWidth.priority = .defaultLow
        let minimum = previewFrame.heightAnchor.constraint(greaterThanOrEqualToConstant: 160)
        minimum.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            previewFrame.topAnchor.constraint(equalTo: previewWrap.topAnchor),
            previewFrame.bottomAnchor.constraint(equalTo: previewWrap.bottomAnchor),
            previewFrame.centerXAnchor.constraint(equalTo: previewWrap.centerXAnchor),
            previewFrame.widthAnchor.constraint(lessThanOrEqualTo: previewWrap.widthAnchor),
            minimum, fullWidth,
            placeholder.centerXAnchor.constraint(equalTo: previewFrame.centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: previewFrame.centerYAnchor),
            toggles.centerXAnchor.constraint(equalTo: previewFrame.centerXAnchor),
            toggles.bottomAnchor.constraint(equalTo: previewFrame.bottomAnchor, constant: -Metrics.space3),
        ])

        microphonePicker.addAction(UIAction { [weak self] _ in self?.openMicrophoneMenu() }, for: .touchUpInside)
        speakerPicker.addAction(UIAction { [weak self] _ in self?.openSpeakerMenu() }, for: .touchUpInside)
        cameraPicker.addAction(UIAction { [weak self] _ in self?.openCameraMenu() }, for: .touchUpInside)
        micProblem.onAction = { Permissions.openAppSettings() }
        cameraProblem.onAction = { Permissions.openAppSettings() }

        let column = UIStackView(arrangedSubviews: [subtitle, previewWrap])
        column.axis = .vertical
        column.spacing = Metrics.space3
        column.setCustomSpacing(Metrics.space4, after: subtitle)
        column.setCustomSpacing(Metrics.space5, after: previewWrap)
        for row in pickerRows() {
            column.addArrangedSubview(row)
        }
        scroll.addSubview(column)
        column.translatesAutoresizingMaskIntoConstraints = false
        let maxWidth = column.widthAnchor.constraint(lessThanOrEqualToConstant: 560)
        let fill = column.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -2 * Metrics.space4)
        fill.priority = .defaultHigh
        // Below the labels' compression resistance, so only the preview gives way; on a screen too short
        // for the 160 pt preview the column scrolls.
        let fitScreen = column.heightAnchor.constraint(lessThanOrEqualTo: scroll.frameLayoutGuide.heightAnchor,
                                                       constant: -2 * Metrics.space4)
        fitScreen.priority = UILayoutPriority(700)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: Metrics.space4),
            column.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -Metrics.space4),
            column.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
            maxWidth, fill, fitScreen,
            previewFrame.heightAnchor.constraint(lessThanOrEqualTo: view.heightAnchor, multiplier: 0.5),
        ])

        // Sticky footer: the connection status on the left, Back and Join now on the right, then the
        // progress strip.
        let border = UIView()
        border.backgroundColor = Palette.border
        border.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(border)
        backButton.addAction(UIAction { [weak self] _ in self?.back() }, for: .touchUpInside)
        joinButton.accessibilityIdentifier = "buttonJoin"
        joinButton.accessibilityLabel = Str.joinNow
        joinButton.addAction(UIAction { [weak self] _ in self?.join() }, for: .touchUpInside)
        for button in [backButton, joinButton] {
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        buildConnectionStatus()
        let footer = UIStackView(arrangedSubviews: [connectionLine, backButton, joinButton])
        footer.spacing = Metrics.space2
        footer.alignment = .center
        footer.setCustomSpacing(Metrics.space3, after: connectionLine)
        let barColumn = UIStackView(arrangedSubviews: [footer, progress])
        barColumn.axis = .vertical
        barColumn.spacing = Metrics.space2
        barColumn.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(barColumn)
        NSLayoutConstraint.activate([
            border.topAnchor.constraint(equalTo: bar.topAnchor),
            border.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            border.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            border.heightAnchor.constraint(equalToConstant: 1),
            barColumn.topAnchor.constraint(equalTo: bar.topAnchor, constant: Metrics.space3),
            barColumn.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: Metrics.space4),
            barColumn.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -Metrics.space4),
            barColumn.bottomAnchor.constraint(equalTo: bar.safeAreaLayoutGuide.bottomAnchor, constant: -Metrics.space3),
        ])
    }

    /// `Str.joiningMeetingAs` with the meeting and the name in bold.
    private func joiningText() -> NSAttributedString {
        let regular: [NSAttributedString.Key: Any] = [.font: Fonts.body(14), .foregroundColor: Palette.textMuted]
        let bold: [NSAttributedString.Key: Any] = [.font: Fonts.body(14, .semibold), .foregroundColor: Palette.text]
        let text = NSMutableAttributedString()
        var rest = Str.joiningMeetingAs
        while let open = rest.range(of: "{"), let close = rest.range(of: "}", range: open.upperBound..<rest.endIndex) {
            text.append(NSAttributedString(string: String(rest[..<open.lowerBound]), attributes: regular))
            switch rest[open.upperBound..<close.lowerBound] {
            case "meeting": text.append(NSAttributedString(string: model.meetingTitle, attributes: bold))
            case "name": text.append(NSAttributedString(string: model.selfName, attributes: bold))
            default: break
            }
            rest = String(rest[close.upperBound...])
        }
        text.append(NSAttributedString(string: rest, attributes: regular))
        return text
    }

    private func previewToggles() -> [UIView] {
        micToggle.addAction(UIAction { [weak self] _ in self?.toggleMic() }, for: .touchUpInside)
        cameraToggle.addAction(UIAction { [weak self] _ in self?.toggleCamera() }, for: .touchUpInside)
        cameraToggle.isEnabled = !model.videoDisabled
        backgroundToggle.accessibilityIdentifier = "toggleBackground"
        backgroundToggle.addAction(UIAction { [weak self] _ in self?.toggleBackground() }, for: .touchUpInside)
        backgroundToggle.isHidden = model.videoDisabled
        return [micToggle, cameraToggle, backgroundToggle]
    }

    private func pickerRows() -> [UIView] {
        backgroundPicker.accessibilityIdentifier = "pickerBackground"
        backgroundPicker.addAction(UIAction { [weak self] _ in
            guard let self = self else { return }
            MeetingModule.shared().presentSettings(from: self, tab: .video)
        }, for: .touchUpInside)
        var rows = [labeled(Str.microphone, microphonePicker, micProblem),
                    labeled(Str.speaker, speakerPicker, nil),
                    labeled(Str.camera, cameraPicker, cameraProblem)]
        if !model.videoDisabled {
            rows.append(labeled(Str.backgroundEffect, backgroundPicker, nil))
        }
        return rows
    }

    /// The connection check's status, left of Back: small text, at most two lines, the remaining width.
    private func buildConnectionStatus() {
        connectionSpinner.color = Palette.textMuted
        connectionSpinner.hidesWhenStopped = true
        connectionSpinner.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
        connectionSpinner.setContentHuggingPriority(.required, for: .horizontal)
        connectionIcon.contentMode = .center
        connectionIcon.setContentHuggingPriority(.required, for: .horizontal)
        connectionLabel.numberOfLines = 2
        connectionLabel.lineBreakMode = .byTruncatingTail
        connectionLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        connectionLine.addArrangedSubview(connectionSpinner)
        connectionLine.addArrangedSubview(connectionIcon)
        connectionLine.addArrangedSubview(connectionLabel)
        connectionLine.spacing = 6
        connectionLine.alignment = .center
        connectionLine.setContentHuggingPriority(.defaultLow, for: .horizontal)
        connectionLine.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        connectionLine.isAccessibilityElement = true
        connectionLine.accessibilityTraits = .updatesFrequently
        connectionLine.accessibilityIdentifier = "textConnectionStatus"
    }

    // MARK: Connection check

    private func startConnectionCheck() {
        connectionPending = true
        showConnection(state: .checking, text: Str.connectionChecking)
        let urls = model.configuration.urls
        connectionCheck.run(signalingUrl: urls.signalingUrl, joinToken: model.configuration.credentials.joinToken,
                            sdkVersion: Versioning.sdkVersion()) { [weak self] result in
            guard let self = self else { return }
            self.connectionPending = false
            self.model.logger.info(msg: result.logLine)
            let status = result.status
            self.showConnection(state: status.state, text: status.text)
        }
    }

    private func showConnection(state: ConnectionCheckResult.State, text: String) {
        connectionLabel.text = text
        connectionLine.accessibilityLabel = text
        switch state {
        case .checking:
            connectionSpinner.startAnimating()
            connectionIcon.isHidden = true
            connectionLabel.textColor = Palette.textMuted
        case .ready:
            connectionSpinner.stopAnimating()
            connectionIcon.isHidden = false
            connectionIcon.image = Icon.check(14)?.withRenderingMode(.alwaysTemplate)
            connectionIcon.tintColor = Palette.success
            connectionLabel.textColor = Palette.success
        case .warning:
            connectionSpinner.stopAnimating()
            connectionIcon.isHidden = false
            connectionIcon.image = Icon.triangleAlert(14)?.withRenderingMode(.alwaysTemplate)
            connectionIcon.tintColor = Palette.warning
            connectionLabel.textColor = Palette.warning
        }
        if state != .checking {
            UIAccessibility.post(notification: .announcement, argument: text)
        }
    }

    private func labeled(_ title: String, _ control: UIView, _ problem: UIView?) -> UIView {
        let label = UILabel.make(title, font: Fonts.fieldLabel, color: Palette.textMuted)
        label.isAccessibilityElement = false
        let stack = UIStackView(arrangedSubviews: [label, control])
        stack.axis = .vertical
        stack.spacing = 6
        if let problem = problem {
            stack.addArrangedSubview(problem)
        }
        return stack
    }

    // MARK: Toggles

    private func renderToggles() {
        let micProblemOn = Permissions.micDenied
        micToggle.apply(micOn && !micProblemOn ? .on : .off,
                        image: micOn && !micProblemOn ? Icon.mic() : Icon.micOff(), problem: micProblemOn)
        micToggle.accessibilityIdentifier = "toggleMic"
        micToggle.accessibilityLabel = micProblemOn ? Str.microphoneBlockedLabel : (micOn ? Str.joinWithMicOn : Str.joinWithMicMuted)
        let camProblem = cameraProblemState != nil
        cameraToggle.apply(cameraOn ? .on : .off, image: cameraOn ? Icon.video() : Icon.videoOff(), problem: camProblem)
        cameraToggle.accessibilityIdentifier = "toggleCamera"
        cameraToggle.accessibilityLabel = camProblem ? Str.cameraBlockedLabel : (cameraOn ? Str.joinWithCameraOn : Str.joinWithCameraOff)
        micProblem.show(micProblemOn ? Str.accessOff(Str.microphone) : nil, action: micProblemOn ? Str.openSettings : nil)
        let effect = config.string(.backgroundEffect)
        let effectOn = effect != "none"
        let wouldUse = effectOn ? effect : (config.remembered("lastBackgroundEffect") ?? "blur")
        backgroundToggle.apply(effectOn ? .feature : .on, image: Icon.sparkles(), problem: false)
        backgroundToggle.accessibilityLabel = Str.backgroundToggle(DemoOptions.spec(.backgroundEffect).label(forValue: wouldUse))
        backgroundToggle.accessibilityValue = effectOn ? "on" : "off"
        backgroundPicker.setValue(DemoOptions.spec(.backgroundEffect).label(forValue: effect), accessibilityName: Str.backgroundEffect)
    }

    /// On: the last effect used (default Blur). Off: remembers the current one, then None.
    private func toggleBackground() {
        let effect = config.string(.backgroundEffect)
        if effect == "none" {
            config.set(.backgroundEffect, text: config.remembered("lastBackgroundEffect") ?? "blur")
        } else {
            config.remember("lastBackgroundEffect", effect)
            config.set(.backgroundEffect, text: "none")
        }
    }

    private func toggleMic() {
        if Permissions.micDenied {
            Permissions.openAppSettings()
            return
        }
        micOn.toggle()
        config.set(.joinMuted, bool: !micOn)
        renderToggles()
    }

    private func toggleCamera() {
        if cameraProblemState == .accessOff {
            Permissions.openAppSettings()
            return
        }
        cameraOn.toggle()
        config.set(.cameraOnAtJoin, bool: cameraOn)
        if cameraOn { openCamera() } else { closeCamera() }
        renderToggles()
    }

    private func openCamera() {
        model.videoModel.attachPreview(preview)
        model.videoModel.startCamera { [weak self] ok in
            guard let self = self else { return }
            if ok {
                self.showPlaceholder(false)
            } else {
                // Turns itself off; the reason shows under the Camera picker.
                self.cameraOn = false
                self.config.set(.cameraOnAtJoin, bool: false)
                self.showPlaceholder(true)
                self.renderToggles()
            }
        }
    }

    private func closeCamera() {
        model.videoModel.stopCamera()
        preview.resetImage()
        showPlaceholder(true)
    }

    private func showPlaceholder(_ visible: Bool) {
        placeholder.isHidden = !visible
        preview.isHidden = visible
        placeholderLabel.text = cameraProblemState == nil ? Str.cameraIsOff : Str.cameraUnavailable
        placeholderLabel.textColor = cameraProblemState == nil ? Palette.tileFg : Palette.warning
    }

    private func cameraProblemChanged(_ problem: VideoModel.CameraProblem?) {
        cameraProblemState = problem
        switch problem {
        case .accessOff?:
            cameraProblem.show(Str.accessOff(Str.camera), action: Str.openSettings)
        case .inUse?:
            cameraProblem.show(Str.deviceInUse("camera"), action: nil)
        case .notFound?:
            cameraProblem.show(Str.deviceNotFound("camera"), action: nil)
        case .failed?:
            cameraProblem.show(Str.deviceFailed("camera"), action: nil)
        case nil:
            cameraProblem.show(nil, action: nil)
        }
        if problem != nil {
            cameraOn = false
            showPlaceholder(true)
        }
        renderToggles()
    }

    // MARK: Pickers

    private func refreshPickers() {
        let active = model.activeAudioDevice
        let input = AVAudioSession.sharedInstance().currentRoute.inputs.first?.portName
        microphonePicker.setValue(input ?? active?.label ?? Str.deviceSelectionUnavailable, accessibilityName: Str.microphone)
        speakerPicker.setValue(model.selectedAudioDevice?.label ?? active?.label ?? Str.deviceSelectionUnavailable,
                               accessibilityName: Str.speaker)
        let camera = model.videoModel.currentCamera
        cameraPicker.setValue(camera.map { VideoModel.label(of: $0) } ?? Str.deviceSelectionUnavailable,
                              accessibilityName: Str.camera)
        cameraPicker.isEnabled = !model.videoDisabled
    }

    private func restoreCamera() {
        if let remembered = config.remembered("device.videoInput"),
           let device = model.videoModel.cameras.first(where: { $0.type.description == remembered }) {
            model.videoModel.selectCamera(device)
        }
    }

    private func openMicrophoneMenu() {
        let levelRow = UIStackView()
        let levelIcon = UIImageView(image: Icon.audioLines()?.withRenderingMode(.alwaysTemplate))
        levelIcon.tintColor = Palette.textMuted
        let bar = LevelBar()
        levelRow.addArrangedSubview(levelIcon)
        levelRow.addArrangedSubview(bar)
        levelRow.spacing = 10
        levelRow.alignment = .center
        levelRow.isLayoutMarginsRelativeArrangement = true
        levelRow.layoutMargins = UIEdgeInsets(top: 12, left: 10, bottom: 12, right: 10)
        levelRow.isAccessibilityElement = true
        levelRow.accessibilityLabel = Str.inputLevel
        levelMeter.onLevel = { [weak bar] percent in bar?.setLevel(percent: percent) }
        levelMeter.start()

        let test = SheetRow(action: SheetAction(micTester.isRunning ? Str.playing : Str.testMicrophone,
                                                detail: Str.testMicrophoneDescription, icon: Icon.circleDot(),
                                                enabled: !micTester.isRunning && Permissions.micStatus == .granted,
                                                handler: {})) { [weak self] _ in
            guard let self = self else { return }
            self.levelMeter.stop()
            self.micTester.start()
        }
        micTester.onLabel = { [weak self, weak test, weak levelRow] label in
            test?.setTitle(label ?? Str.testMicrophone, enabled: label == nil)
            if label == nil, levelRow?.window != nil { self?.levelMeter.start() }
        }
        micTester.onFailure = { message in ToastCenter.shared.show(message) }

        var items: [SheetItem] = [
            .note(Str.microphoneRouteNote),
            SheetItem.action(SheetAction(Str.noiseSuppression, detail: Str.noiseSuppressionDescription, icon: Icon.audioLines(),
                                checked: config.bool(.noiseSuppression), keepOpen: true) { [weak self] in
                    guard let self = self else { return }
                    self.config.set(.noiseSuppression, bool: !self.config.bool(.noiseSuppression))
                }),
            .separator,
        ]
        if Permissions.micStatus == .granted {
            items.append(.custom(levelRow))
        } else {
            levelMeter.stop()
            items.append(.note(Str.accessOff(Str.microphone)))
        }
        items.append(.custom(test))
        SheetViewController.present(from: self, title: Str.microphone, items: items) { [weak self] in
            self?.levelMeter.stop()
            self?.micTester.cancel()
            self?.refreshPickers()
        }
    }

    private func openSpeakerMenu() {
        var items = DeviceMenu.speakers(model) { [weak self] in self?.refreshPickers() }
        items.append(.separator)
        let tone = SheetRow(action: SheetAction(Str.playTestSound, detail: Str.playTestSoundDescription, icon: Icon.play(),
                                                handler: {})) { [weak self] row in
            self?.testTone.play()
            row.setTitle(Str.playing, enabled: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(TestTone.playMs)) { [weak row] in
                row?.setTitle(Str.playTestSound, enabled: true)
            }
        }
        items.append(.custom(tone))
        SheetViewController.present(from: self, title: Str.speaker, items: items) { [weak self] in self?.refreshPickers() }
    }

    private func openCameraMenu() {
        let items = DeviceMenu.cameras(model.videoModel) { [weak self] device in
            self?.config.remember("device.videoInput", device.type.description)
            self?.refreshPickers()
        }
        SheetViewController.present(from: self, title: Str.camera, items: items)
    }

    // MARK: Back / Join

    private func stopTools() {
        levelMeter.stop()
        micTester.cancel()
        testTone.stop()
    }

    private func back() {
        stopTools()
        onBack?()
    }

    /// Stops the previews and tests, keeps the camera running if it is on (it becomes the local video),
    /// then hands over to the meeting with the mute and camera choices.
    private func join() {
        guard !joining else { return }
        joining = true
        Haptics.toggle()
        // Its signaling socket uses this attendee's join token: close it before audio starts.
        connectionCheck.cancel()
        // The footer keeps the status slot so Back and Join now stay put.
        connectionSpinner.stopAnimating()
        connectionIcon.isHidden = true
        connectionLabel.text = nil
        connectionLine.isAccessibilityElement = false
        joinButton.isEnabled = false
        backButton.isEnabled = false
        progress.setRunning(true, label: Str.joining)
        stopTools()
        model.videoModel.attachPreview(nil)
        if !cameraOn {
            model.videoModel.stopCamera()
        }
        onJoin?(!micOn || Permissions.micDenied, cameraOn && cameraProblemState == nil)
    }
}

/// `.device-problem`: red triangle + 12 pt muted text, optional "Open Settings" button.
final class ProblemLine: UIStackView {
    private let icon = UIImageView(image: Icon.triangleAlert()?.withRenderingMode(.alwaysTemplate))
    private let label = UILabel.make(nil, font: Fonts.small, color: Palette.textMuted, lines: 0)
    private let button = DemoButton(nil, style: .ghost, small: true)
    var onAction: (() -> Void)?

    init() {
        super.init(frame: .zero)
        spacing = 6
        alignment = .center
        icon.tintColor = Palette.danger
        icon.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.addAction(UIAction { [weak self] _ in self?.onAction?() }, for: .touchUpInside)
        addArrangedSubview(icon)
        addArrangedSubview(label)
        addArrangedSubview(button)
        isHidden = true
        accessibilityElements = [label, button]
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(_ text: String?, action: String?) {
        isHidden = text == nil
        label.text = text
        button.setTitle(action, for: .normal)
        button.isHidden = action == nil
        if text != nil {
            UIAccessibility.post(notification: .announcement, argument: text)
        }
    }
}
