//
//  SettingsViewController.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import AmazonChimeSDK
import PhotosUI
import UIKit

/// Settings as a full-screen sheet: tabs General / Audio / Video / Captions (+ developer:
/// Meeting creation, Replica meeting, Attendee creation), rows generated from `DemoOptions`, and the
/// footer "Show developer options" switch, Reset (with Undo) and Done.
final class SettingsViewController: UIViewController {
    private let config: DemoConfig
    private weak var meeting: MeetingModel?
    private var currentGroup: OptionGroup
    private let tabRow = UIStackView()
    private let rows = UIStackView()
    private let scroll = UIScrollView()
    private let developerSwitch = UISwitch()
    private var token: UUID?
    private var editingText = false
    // Device rows (Audio: Devices, Video: Camera), when there is a meeting to take the devices from.
    private weak var devicesModel: MeetingModel?
    private var pickers: DevicePickers?
    private let cameraFrame = UIView()
    private let cameraPreview = DefaultVideoRenderView()
    private let cameraOffLabel = UILabel.make(Str.cameraIsOff, font: Fonts.body(14), color: Palette.tileFg, align: .center)
    private let inputLevelRow = UIStackView()
    private let inputLevelBar = LevelBar()
    private let micProblem = ProblemLine()
    private var levelRunning = false
    private var previewAttached = false
    private var previewCamera = PreviewCamera()
    private let backgroundImages = MeetingModule.shared().backgroundImages
    private var thumbnails: [String: UIImage] = [:]

    init(config: DemoConfig, meeting: MeetingModel?, devices: MeetingModel?, initialTab: OptionGroup) {
        self.config = config
        self.meeting = meeting
        devicesModel = devices
        currentGroup = initialTab
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    deinit {
        if let token = token { config.removeListener(token) }
    }

    private var inMeeting: Bool { meeting != nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Palette.bgElevated
        overrideUserInterfaceStyle = MeetingModule.shared().root.overrideUserInterfaceStyle
        buildLayout()
        buildDeviceViews()
        token = config.addListener { [weak self] key in
            guard let self = self, !self.editingText else { return }
            if key == .theme {
                self.overrideUserInterfaceStyle = MeetingModule.shared().root.overrideUserInterfaceStyle
            }
            self.render()
        }
        render()
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)),
                                               name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        // Back from the Settings app: the microphone permission may have changed.
        NotificationCenter.default.addObserver(self, selector: #selector(appBecameActive),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    @objc private func appBecameActive() {
        guard !editingText else { return }
        render()
    }

    override func accessibilityPerformEscape() -> Bool {
        done()
        return true
    }

    /// The keyboard covers the lower rows and the footer: the rows scroll above it, to the field in use.
    @objc private func keyboardChanged(_ notification: Notification) {
        let overlap = max(0, view.keyboardOverlap(notification) - (view.bounds.maxY - scroll.frame.maxY))
        scroll.contentInset.bottom = overlap
        scroll.verticalScrollIndicatorInsets.bottom = overlap
        if overlap > 0 { scrollToEditingField() }
    }

    private func scrollToEditingField() {
        guard let field = firstResponder(in: rows) else { return }
        rows.layoutIfNeeded()
        scroll.scrollRectToVisible(scroll.convert(field.bounds, from: field).insetBy(dx: 0, dy: -12), animated: true)
    }

    private func firstResponder(in root: UIView) -> UIView? {
        if root.isFirstResponder { return root }
        for child in root.subviews {
            if let found = firstResponder(in: child) { return found }
        }
        return nil
    }

    /// A control that `render()` rebuilds was used: VoiceOver moves to its new instance once the rows have
    /// been rebuilt (on the next turn, after every render the change caused).
    private func focusAfterRender(_ identifier: String) {
        guard UIAccessibility.isVoiceOverRunning else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let control = self.descendant(withIdentifier: identifier, in: self.view) else { return }
            UIAccessibility.post(notification: .layoutChanged, argument: control)
        }
    }

    private func identifier(_ spec: OptionSpec) -> String { "setting-\(spec.param ?? spec.key.rawValue)" }

    private func descendant(withIdentifier identifier: String, in root: UIView) -> UIView? {
        if root.accessibilityIdentifier == identifier { return root }
        for child in root.subviews {
            if let found = descendant(withIdentifier: identifier, in: child) { return found }
        }
        return nil
    }

    private func buildLayout() {
        let title = UILabel.make(Str.settingsTitle, font: Fonts.dialogTitle)
        title.accessibilityTraits = .header
        let close = IconButton(Icon.close(16), label: Str.close, size: 34, tint: Palette.textMuted)
        close.addAction(UIAction { [weak self] _ in self?.done() }, for: .touchUpInside)
        let header = UIStackView(arrangedSubviews: [title, UIView(), close])
        header.alignment = .center

        let tabScroll = UIScrollView()
        tabScroll.showsHorizontalScrollIndicator = false
        tabRow.spacing = 4
        tabScroll.addSubview(tabRow)
        tabRow.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            tabRow.topAnchor.constraint(equalTo: tabScroll.contentLayoutGuide.topAnchor),
            tabRow.bottomAnchor.constraint(equalTo: tabScroll.contentLayoutGuide.bottomAnchor),
            tabRow.leadingAnchor.constraint(equalTo: tabScroll.contentLayoutGuide.leadingAnchor),
            tabRow.trailingAnchor.constraint(equalTo: tabScroll.contentLayoutGuide.trailingAnchor),
            tabRow.heightAnchor.constraint(equalTo: tabScroll.frameLayoutGuide.heightAnchor),
            tabScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 40),
        ])

        rows.axis = .vertical
        scroll.keyboardDismissMode = .interactive
        scroll.addSubview(rows)
        rows.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            rows.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 8),
            rows.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            rows.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 20),
            rows.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -20),
        ])

        developerSwitch.isOn = config.bool(.developerMode)
        developerSwitch.onTintColor = Palette.accent
        developerSwitch.accessibilityLabel = Str.developerOptions
        developerSwitch.accessibilityIdentifier = "switchDeveloperMode"
        developerSwitch.addAction(UIAction { [weak self] _ in
            guard let self = self else { return }
            self.config.set(.developerMode, bool: self.developerSwitch.isOn)
        }, for: .valueChanged)
        let devLabel = UILabel.make(Str.developerOptions, font: Fonts.body(13), color: Palette.textMuted, lines: 0)
        devLabel.isAccessibilityElement = false
        let reset = DemoButton(Str.reset, style: .ghost)
        reset.accessibilityHint = Str.resetTitle
        reset.addAction(UIAction { [weak self] _ in self?.reset() }, for: .touchUpInside)
        let done = DemoButton(Str.done, style: .primary)
        done.accessibilityIdentifier = "buttonSettingsDone"
        done.addAction(UIAction { [weak self] _ in self?.done() }, for: .touchUpInside)
        let footer = UIStackView(arrangedSubviews: [developerSwitch, devLabel, UIView(), reset, done])
        footer.spacing = Metrics.space2
        footer.alignment = .center
        devLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let top = UIStackView(arrangedSubviews: [header, tabScroll])
        top.axis = .vertical
        top.spacing = Metrics.space2
        for view in [top, scroll, footer] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            self.view.addSubview(view)
        }
        let topBorder = UIView()
        let bottomBorder = UIView()
        for border in [topBorder, bottomBorder] {
            border.backgroundColor = Palette.border
            border.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(border)
            border.heightAnchor.constraint(equalToConstant: 1).isActive = true
            border.leadingAnchor.constraint(equalTo: view.leadingAnchor).isActive = true
            border.trailingAnchor.constraint(equalTo: view.trailingAnchor).isActive = true
        }
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: guide.topAnchor, constant: 8),
            top.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 20),
            top.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -12),
            topBorder.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 4),
            scroll.topAnchor.constraint(equalTo: topBorder.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            bottomBorder.topAnchor.constraint(equalTo: scroll.bottomAnchor),
            footer.topAnchor.constraint(equalTo: bottomBorder.bottomAnchor, constant: 12),
            footer.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 20),
            footer.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -20),
            footer.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -12),
        ])
    }

    // MARK: Visibility

    /// Shown iff: user audience or developer mode; `showIf` passes; not a create-time option in a meeting.
    private func visible(_ spec: OptionSpec) -> Bool {
        if spec.hidden { return false }
        if spec.audience == .developer && !config.bool(.developerMode) { return false }
        if inMeeting && spec.applies == .create { return false }
        return spec.showIf?(config.snapshot) ?? true
    }

    private func visibleTabs() -> [OptionGroup] {
        OptionGroup.allCases.filter { group in
            group == .general || group == .video || (group == .audio && devicesModel != nil)
                || DemoOptions.all.contains { $0.group == group && visible($0) }
        }
    }

    // MARK: Render

    private func render() {
        developerSwitch.isOn = config.bool(.developerMode)
        let tabs = visibleTabs()
        if !tabs.contains(currentGroup) { currentGroup = .general }
        tabRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for group in tabs {
            let button = UIButton(type: .system)
            button.setTitle(group.label, for: .normal)
            button.titleLabel?.font = Fonts.body(14, group == currentGroup ? .semibold : .regular)
            button.titleLabel?.adjustsFontForContentSizeCategory = true
            button.setTitleColor(Palette.text, for: .normal)
            button.backgroundColor = group == currentGroup ? Palette.surfaceActive : .clear
            button.layer.cornerRadius = Metrics.radiusS
            button.contentEdgeInsets = UIEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
            button.accessibilityTraits = group == currentGroup ? [.button, .selected] : .button
            button.accessibilityIdentifier = "settingsTab\(group.rawValue)"
            button.addAction(UIAction { [weak self] _ in
                self?.currentGroup = group
                self?.render()
                self?.focusAfterRender("settingsTab\(group.rawValue)")
            }, for: .touchUpInside)
            tabRow.addArrangedSubview(button)
        }
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for view in contributedRows(currentGroup) {
            rows.addArrangedSubview(view)
        }
        // Rows without a section (live first, then join / create), then titled sections, in `DemoOptions.all` order.
        let specs = DemoOptions.all.filter { $0.group == currentGroup && visible($0) }
        let unsectioned = specs.filter { $0.section == nil }
        for spec in unsectioned.filter({ $0.applies == .live }) + unsectioned.filter({ $0.applies != .live }) {
            rows.addArrangedSubview(row(for: spec))
        }
        var sections: [String] = []
        for spec in specs {
            if let section = spec.section, !sections.contains(section) { sections.append(section) }
        }
        for section in sections {
            let inSection = specs.filter { $0.section == section }
            rows.addArrangedSubview(sectionTitle(section))
            for spec in inSection {
                rows.addArrangedSubview(row(for: spec))
            }
            if section == Str.backgroundSection {
                for view in backgroundGalleryRows() {
                    rows.addArrangedSubview(view)
                }
            }
        }
        if currentGroup == .general {
            rows.addArrangedSubview(generalActions())
        }
        updateDeviceTools()
    }

    // MARK: Devices

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        pickers?.stop()
        levelRunning = false
        detachPreview()
        updatePreviewCamera(showing: false)
    }

    /// The device page's pickers and a camera preview; built once and re-added on every render.
    private func buildDeviceViews() {
        guard let model = devicesModel else { return }
        let pickers = DevicePickers(model: model, config: config, inMeeting: inMeeting, levelInSheet: false)
        pickers.presenter = self
        pickers.onMicTestFinished = { [weak self] in
            self?.levelRunning = false
            self?.updateDeviceTools()
        }
        self.pickers = pickers
        let levelIcon = UIImageView(image: Icon.audioLines()?.withRenderingMode(.alwaysTemplate))
        levelIcon.tintColor = Palette.textMuted
        inputLevelRow.addArrangedSubview(levelIcon)
        inputLevelRow.addArrangedSubview(inputLevelBar)
        inputLevelRow.spacing = 10
        inputLevelRow.alignment = .center
        inputLevelRow.isLayoutMarginsRelativeArrangement = true
        inputLevelRow.layoutMargins = UIEdgeInsets(top: 10, left: 4, bottom: 4, right: 4)
        inputLevelRow.isAccessibilityElement = true
        inputLevelRow.accessibilityLabel = Str.inputLevel
        micProblem.onAction = { Permissions.openAppSettings() }
        cameraFrame.backgroundColor = Palette.tileBg
        cameraFrame.layer.cornerRadius = Metrics.radiusL
        cameraFrame.clipsToBounds = true
        cameraPreview.contentMode = .scaleAspectFill
        cameraPreview.accessibilityIdentifier = "settingsCameraPreview"
        cameraFrame.addSubview(cameraPreview)
        cameraPreview.pinEdges(to: cameraFrame)
        cameraOffLabel.translatesAutoresizingMaskIntoConstraints = false
        cameraFrame.addSubview(cameraOffLabel)
        cameraFrame.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            cameraFrame.heightAnchor.constraint(equalToConstant: 260),
            cameraOffLabel.centerXAnchor.constraint(equalTo: cameraFrame.centerXAnchor),
            cameraOffLabel.centerYAnchor.constraint(equalTo: cameraFrame.centerYAnchor),
        ])
    }

    private var micBlocked: Bool {
        Permissions.micStatus != .granted || (devicesModel?.listenOnly ?? false) || !microphoneOpened
    }

    private var microphoneOpened: Bool { devicesModel?.audioDevicesOption.microphone ?? true }

    /// Ahead of the option rows. Audio: Devices (Microphone with its level, Speaker). Video: Camera
    /// (preview, Camera, and Resolution for developers).
    private func contributedRows(_ group: OptionGroup) -> [UIView] {
        guard let model = devicesModel, let pickers = pickers else { return [] }
        switch group {
        case .audio:
            var views: [UIView] = [sectionTitle(Str.devicesSection), deviceField(Str.microphone, pickers.microphone)]
            if micBlocked {
                if microphoneOpened {
                    micProblem.show(Str.accessOff(Str.microphone), action: Permissions.micDenied ? Str.openSettings : nil)
                    views.append(micProblem)
                }
            } else {
                views.append(inputLevelRow)
            }
            views.append(deviceField(Str.speaker, pickers.speaker))
            return views
        case .video:
            guard !model.videoDisabled else { return [] }
            var views: [UIView] = [sectionTitle(Str.cameraSection), cameraFrame, deviceField(Str.camera, pickers.camera)]
            if config.bool(.developerMode) {
                views.append(deviceField(Str.resolution, pickers.resolution))
            }
            return views
        default:
            return []
        }
    }

    private func deviceField(_ title: String, _ control: UIView) -> UIView {
        let label = UILabel.make(title, font: Fonts.fieldLabel, color: Palette.textMuted)
        label.isAccessibilityElement = false
        let stack = UIStackView(arrangedSubviews: [label, control])
        stack.axis = .vertical
        stack.spacing = 6
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = UIEdgeInsets(top: 12, left: 0, bottom: 0, right: 0)
        return stack
    }

    /// The level runs while the Audio tab shows; the preview while the Video tab shows, with the camera
    /// started for it when your video is off.
    private func updateDeviceTools() {
        guard let model = devicesModel, let pickers = pickers else { return }
        pickers.refresh()
        let wantsLevel = currentGroup == .audio && !micBlocked
        if wantsLevel && !levelRunning {
            levelRunning = true
            pickers.level.start { [weak self] percent in self?.inputLevelBar.setLevel(percent: percent) }
        } else if !wantsLevel && levelRunning {
            levelRunning = false
            pickers.level.stop()
        }
        let wantsPreview = currentGroup == .video && !model.videoDisabled
        updatePreviewCamera(showing: wantsPreview)
        let showPreview = wantsPreview && model.videoModel.isCameraRunning
        cameraOffLabel.isHidden = showPreview
        cameraPreview.isHidden = !showPreview
        if showPreview && !previewAttached {
            previewAttached = true
            model.videoModel.attachPreview(cameraPreview)
        } else if !showPreview {
            detachPreview()
        }
    }

    private func detachPreview() {
        guard previewAttached else { return }
        previewAttached = false
        devicesModel?.videoModel.attachPreview(nil)
    }

    private func updatePreviewCamera(showing: Bool) {
        guard let video = devicesModel?.videoModel else { return }
        switch previewCamera.update(showing: showing, cameraRunning: video.isCameraRunning, sending: video.isSending) {
        case .start:
            video.startCamera { [weak self] _ in
                guard let self = self, self.previewCamera.startedCamera else { return }
                self.updateDeviceTools()
            }
        case .stop:
            video.stopCamera()
        case .none:
            break
        }
    }

    /// The background colour presets, shared with the other demo apps.
    static let backgroundColors: [(String, String)] = Array(zip(Str.colorNames,
        ["#1d4ed8", "#0f766e", "#15803d", "#7e22ce", "#be123c", "#334155", "#e7e5e4"]))

    /// Background thumbnails: Images (the Beach sample, your uploads, Upload image) and Colors (seven
    /// swatches). Picking one sets the effect; the pressed tile reflects the current effect and choice.
    private func backgroundGalleryRows() -> [UIView] {
        let effect = config.string(.backgroundEffect)
        let color = config.string(.backgroundColor).lowercased()
        let selectedImage = config.string(.backgroundImage)
        let beach = galleryTile(label: Str.beach, image: UIImage(named: "beach"), color: nil,
                                selected: effect == "image" && selectedImage.isEmpty,
                                identifier: "settingsBackground-beach") { [weak self] in
            self?.selectBackgroundImage("", identifier: "settingsBackground-beach")
        }
        let uploads = backgroundImages.names.enumerated().map { index, name in
            uploadedTile(name, position: index + 1, selected: effect == "image" && selectedImage == name)
        }
        let plus = Icon.imagePlus(20)?.withTintColor(Palette.tileFg, renderingMode: .alwaysOriginal)
        let upload = galleryTile(label: Str.uploadImage, image: plus, color: nil, selected: false,
                                 identifier: "settingsBackground-upload") { [weak self] in
            self?.pickBackgroundImage()
        }
        var swatches: [UIView] = []
        for (name, hex) in SettingsViewController.backgroundColors {
            let identifier = "settingsBackground-\(hex)"
            swatches.append(galleryTile(label: name, image: nil, color: UIColor(hexString: hex),
                                        selected: effect == "color" && color == hex, identifier: identifier) { [weak self] in
                self?.config.set(.backgroundColor, text: hex)
                self?.config.set(.backgroundEffect, text: "color")
                self?.focusAfterRender(identifier)
            })
        }
        return [gallery(Str.imagesSection, [beach] + uploads + [upload]), gallery(Str.colorsSection, swatches)]
    }

    private func uploadedTile(_ name: String, position: Int, selected: Bool) -> UIView {
        let identifier = "settingsBackground-yourImage-\(position)"
        let tile = galleryTile(label: Str.yourImage(position), image: thumbnail(name), color: nil, selected: selected,
                               identifier: identifier) { [weak self] in
            self?.selectBackgroundImage(name, identifier: identifier)
        }
        let delete = UIButton(type: .custom)
        delete.setImage(Icon.close(10)?.withTintColor(Palette.onMedia, renderingMode: .alwaysOriginal), for: .normal)
        delete.backgroundColor = Palette.mediaScrimStrong
        delete.layer.cornerRadius = 11
        delete.accessibilityLabel = Str.deleteYourImage(position)
        delete.accessibilityIdentifier = "settingsBackground-deleteYourImage-\(position)"
        delete.addAction(UIAction { [weak self] _ in
            self?.deleteBackgroundImage(name, position: position)
        }, for: .touchUpInside)
        let container = UIView()
        container.addSubview(tile)
        tile.pinEdges(to: container)
        container.addSubview(delete)
        delete.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            delete.widthAnchor.constraint(equalToConstant: 22),
            delete.heightAnchor.constraint(equalToConstant: 22),
            delete.topAnchor.constraint(equalTo: container.topAnchor, constant: 2),
            delete.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -2),
        ])
        return container
    }

    private func thumbnail(_ name: String) -> UIImage? {
        if let cached = thumbnails[name] { return cached }
        guard let data = backgroundImages.data(name), let image = UIImage(data: data),
              image.size.width > 0, image.size.height > 0 else { return nil }
        let scale = max(56 / image.size.width, 44 / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let thumbnail = UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        thumbnails[name] = thumbnail
        return thumbnail
    }

    /// `name` is an upload, "" the beach sample.
    private func selectBackgroundImage(_ name: String, identifier: String) {
        config.set(.backgroundImage, text: name)
        config.set(.backgroundEffect, text: "image")
        focusAfterRender(identifier)
    }

    /// Deleting the image in use falls back to the beach sample.
    private func deleteBackgroundImage(_ name: String, position: Int) {
        backgroundImages.delete(name)
        thumbnails.removeValue(forKey: name)
        let current = config.string(.backgroundImage)
        let selection = backgroundImages.selection(current)
        if selection == current {
            render()
        } else {
            config.set(.backgroundImage, text: selection)
        }
        let remaining = backgroundImages.names.count
        focusAfterRender(remaining >= position ? "settingsBackground-yourImage-\(position)" : "settingsBackground-upload")
    }

    private func pickBackgroundImage() {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 1
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        present(picker, animated: true)
    }

    private func gallery(_ title: String, _ tiles: [UIView]) -> UIView {
        let heading = UILabel.make(title, font: Fonts.fieldLabel, color: Palette.textMuted)
        heading.accessibilityTraits = .header
        let grid = UIStackView()
        grid.axis = .vertical
        grid.spacing = Metrics.space2
        // Four 56 pt tiles per row fit a 320 pt window; a spacer ends every row.
        var row: UIStackView?
        for (index, tile) in tiles.enumerated() {
            if index % 4 == 0 {
                let newRow = UIStackView()
                newRow.spacing = Metrics.space2
                grid.addArrangedSubview(newRow)
                row = newRow
            }
            row?.addArrangedSubview(tile)
        }
        for case let tileRow as UIStackView in grid.arrangedSubviews {
            tileRow.addArrangedSubview(UIView())
        }
        let stack = UIStackView(arrangedSubviews: [heading, grid])
        stack.axis = .vertical
        stack.spacing = 6
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = UIEdgeInsets(top: 12, left: 0, bottom: 4, right: 0)
        return stack
    }

    private func galleryTile(label: String, image: UIImage?, color: UIColor?, selected: Bool, identifier: String,
                             action: @escaping () -> Void) -> UIView {
        let button = UIButton(type: .custom)
        button.backgroundColor = color ?? Palette.tileBg
        if let image = image {
            button.setImage(image, for: .normal)
            button.imageView?.contentMode = .scaleAspectFill
        }
        button.clipsToBounds = true
        button.layer.cornerRadius = Metrics.radiusS
        button.layer.borderWidth = selected ? 2 : 1
        button.layer.borderColor = (selected ? Palette.accent : Palette.border).resolvedColor(with: traitCollection).cgColor
        button.accessibilityLabel = label
        button.accessibilityIdentifier = identifier
        button.accessibilityTraits = selected ? [.button, .selected] : .button
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 56),
            button.heightAnchor.constraint(equalToConstant: 44),
        ])
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }

    private func sectionTitle(_ text: String) -> UIView {
        let label = UILabel.make(text.uppercased(), font: Fonts.sectionHeader, color: Palette.textMuted)
        label.accessibilityLabel = text
        label.accessibilityTraits = .header
        let wrapper = UIView()
        wrapper.addSubview(label)
        label.pinEdges(to: wrapper, insets: UIEdgeInsets(top: 20, left: 0, bottom: 4, right: 0))
        return wrapper
    }

    private func generalActions() -> UIView {
        let copy = DemoButton(Str.copyJoinLinkWithOptions, style: .ghost, small: true)
        copy.addAction(UIAction { [weak self] _ in
            guard let self = self else { return }
            UIPasteboard.general.string = self.config.shareLink(base: MeetingModule.shared().api.baseUrl)
            ToastCenter.shared.show(Str.joinLinkCopied, durationMs: 2500)
        }, for: .touchUpInside)
        let row = UIStackView(arrangedSubviews: [copy, UIView()])
        row.isLayoutMarginsRelativeArrangement = true
        row.layoutMargins = UIEdgeInsets(top: 16, left: 0, bottom: 0, right: 0)
        return row
    }

    /// One setting row: label + help on the left, control on the right (segmented rows stack).
    private func row(for spec: OptionSpec) -> UIView {
        let label = UILabel.make(spec.label, font: Fonts.body(14), lines: 0)
        label.isAccessibilityElement = false
        let texts = UIStackView(arrangedSubviews: [label])
        texts.axis = .vertical
        texts.spacing = 2
        if let help = spec.help {
            texts.addArrangedSubview(UILabel.make(help, font: Fonts.help, color: Palette.textMuted, lines: 0))
        }
        let control: UIView
        var stacked = false
        switch spec.kind {
        case .boolean:
            let toggle = UISwitch()
            toggle.isOn = config.bool(spec.key)
            toggle.onTintColor = Palette.accent
            toggle.accessibilityLabel = spec.label
            toggle.accessibilityIdentifier = identifier(spec)
            toggle.addAction(UIAction { [weak self, weak toggle] _ in
                guard let self = self, let toggle = toggle else { return }
                self.config.set(spec.key, bool: toggle.isOn)
                self.focusAfterRender(self.identifier(spec))
            }, for: .valueChanged)
            control = toggle
        case let .select(choices, segmented):
            if segmented {
                let segments = UISegmentedControl(items: choices.map { $0.label })
                segments.selectedSegmentIndex = choices.firstIndex { $0.value == config.string(spec.key) } ?? 0
                segments.selectedSegmentTintColor = Palette.accentStrong
                segments.setTitleTextAttributes([.foregroundColor: UIColor.white], for: .selected)
                segments.accessibilityLabel = spec.label
                segments.accessibilityIdentifier = identifier(spec)
                segments.addAction(UIAction { [weak self, weak segments] _ in
                    guard let index = segments?.selectedSegmentIndex else { return }
                    guard let self = self, index >= 0, index < choices.count else { return }
                    self.config.set(spec.key, text: choices[index].value)
                    self.focusAfterRender(self.identifier(spec))
                }, for: .valueChanged)
                control = segments
                stacked = true
            } else {
                let button = SelectButton(icon: nil)
                button.setValue(spec.label(forValue: config.string(spec.key)), accessibilityName: spec.label)
                button.accessibilityIdentifier = identifier(spec)
                button.addAction(UIAction { [weak self] _ in self?.pick(spec, choices: choices) }, for: .touchUpInside)
                button.widthAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true
                control = button
            }
        case let .text(placeholder, _):
            let field = settingField(spec, placeholder: placeholder, numeric: false)
            control = field
            stacked = true
        case .multilineText:
            control = settingTextView(spec)
            stacked = true
        case let .number(_, _, placeholder):
            let field = settingField(spec, placeholder: placeholder, numeric: true)
            control = field
        }
        let row = UIStackView()
        if stacked {
            row.axis = .vertical
            row.spacing = Metrics.space2
            row.addArrangedSubview(texts)
            row.addArrangedSubview(control)
        } else {
            row.axis = .horizontal
            row.spacing = Metrics.space4
            row.alignment = .center
            row.addArrangedSubview(texts)
            row.addArrangedSubview(control)
            control.setContentHuggingPriority(.required, for: .horizontal)
            control.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        row.isLayoutMarginsRelativeArrangement = true
        row.layoutMargins = UIEdgeInsets(top: 10, left: 0, bottom: 10, right: 0)
        let wrapper = UIView()
        let border = UIView()
        border.backgroundColor = Palette.border
        wrapper.addSubview(row)
        wrapper.addSubview(border)
        row.translatesAutoresizingMaskIntoConstraints = false
        border.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: wrapper.topAnchor),
            row.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor),
            border.topAnchor.constraint(equalTo: row.bottomAnchor),
            border.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor),
            border.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor),
            border.heightAnchor.constraint(equalToConstant: 1),
            border.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor),
        ])
        return wrapper
    }

    private func settingField(_ spec: OptionSpec, placeholder: String, numeric: Bool) -> DemoTextField {
        let field = DemoTextField()
        field.text = config.string(spec.key)
        field.setMutedPlaceholder(placeholder)
        field.accessibilityLabel = spec.label
        field.accessibilityIdentifier = identifier(spec)
        field.keyboardType = numeric ? .numberPad : (spec.key == .serverUrl ? .URL : .default)
        field.returnKeyType = .done
        if numeric {
            field.widthAnchor.constraint(equalToConstant: 140).isActive = true
            // The number pad has no Return key.
            let bar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
            bar.items = [UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
                         UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak field] _ in
                             field?.resignFirstResponder()
                         })]
            field.inputAccessoryView = bar
        }
        field.addAction(UIAction { [weak self] _ in self?.beginEditingText() }, for: .editingDidBegin)
        let commit = UIAction { [weak self, weak field] _ in
            guard let self = self, let field = field else { return }
            if !self.commitText(spec, (field.text ?? "").trimmingCharacters(in: .whitespaces)) {
                field.text = self.config.string(spec.key)
            }
        }
        field.addAction(commit, for: .editingDidEnd)
        field.addAction(UIAction { [weak field] _ in field?.resignFirstResponder() }, for: .editingDidEndOnExit)
        return field
    }

    /// Override join info also says under the field whether Continue will use it, or why not.
    private func settingTextView(_ spec: OptionSpec) -> UIView {
        let textView = DemoTextView()
        textView.text = config.string(spec.key)
        textView.accessibilityLabel = spec.label
        textView.accessibilityIdentifier = identifier(spec)
        textView.onBeginEditing = { [weak self] in self?.beginEditingText() }
        textView.onEndEditing = { [weak self, weak textView] in
            guard let self = self, let textView = textView else { return }
            _ = self.commitText(spec, textView.text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        guard spec.key == .joinInfoOverride, let result = JoinInfoOverride.parse(config.string(spec.key)) else { return textView }
        let status: UILabel
        switch result {
        case let .success(response):
            status = UILabel.make(Str.joinInfoOverrideReady(JoinInfoOverride.meetingTitle(response), JoinInfoOverride.name(response)),
                                  font: Fonts.help, color: Palette.textMuted, lines: 0)
        case let .failure(error):
            status = UILabel.make(error.message, font: Fonts.help, color: Palette.danger, lines: 0)
        }
        status.accessibilityIdentifier = "settingJoinInfoOverrideStatus"
        let stack = UIStackView(arrangedSubviews: [textView, status])
        stack.axis = .vertical
        stack.spacing = 6
        return stack
    }

    private func beginEditingText() {
        editingText = true
        // Moving from one field to another keeps the keyboard up, so no keyboard notification comes.
        DispatchQueue.main.async { [weak self] in self?.scrollToEditingField() }
    }

    /// False when `raw` does not validate.
    private func commitText(_ spec: OptionSpec, _ raw: String) -> Bool {
        let value = spec.parse(raw)
        if let value = value {
            config.set(spec.key, value) // no render yet: `editingText` is still set
        }
        editingText = false
        // Rebuilding the rows now would remove a field that is just taking focus; that field's own
        // commit renders instead.
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.editingText else { return }
            self.render()
        }
        return value != nil
    }

    private func pick(_ spec: OptionSpec, choices: [OptionChoice]) {
        let current = config.string(spec.key)
        let items: [SheetItem] = choices.map { choice -> SheetItem in
            SheetItem.action(SheetAction(choice.label, checked: choice.value == current) { [weak self] in
                guard let self = self else { return }
                self.config.set(spec.key, text: choice.value)
                self.focusAfterRender(self.identifier(spec))
            })
        }
        SheetViewController.present(from: self, title: spec.label, items: items)
    }

    // MARK: Footer

    private func reset() {
        view.endEditing(true)
        let undo = config.resetToDefaults()
        ToastCenter.shared.show(Str.settingsReset, durationMs: 8000, actions: [
            ToastCenter.Action(title: Str.undo, handler: undo),
        ])
    }

    private func done() {
        view.endEditing(true)
        dismiss(animated: true)
    }
}

extension SettingsViewController: PHPickerViewControllerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider else { return }
        guard provider.canLoadObject(ofClass: UIImage.self) else {
            ToastCenter.shared.show(Str.imageUnreadable, durationMs: 6000)
            return
        }
        let config = self.config
        let store = backgroundImages
        let focus = { [weak self] (identifier: String) in self?.focusAfterRender(identifier) }
        provider.loadObject(ofClass: UIImage.self) { object, _ in
            let jpeg = (object as? UIImage)?.backgroundUploadJPEG()
            DispatchQueue.main.async {
                guard let jpeg = jpeg else {
                    ToastCenter.shared.show(Str.imageUnreadable, durationMs: 6000)
                    return
                }
                let (name, saved) = store.add(jpeg)
                if !saved {
                    ToastCenter.shared.show(Str.imageNotSaved, durationMs: 6000)
                }
                config.set(.backgroundImage, text: name)
                config.set(.backgroundEffect, text: "image")
                focus("settingsBackground-yourImage-\(store.names.count)")
            }
        }
    }
}

private extension UIImage {
    /// Upright, at most 1280 px on the longest side, as JPEG.
    func backgroundUploadJPEG() -> Data? {
        guard size.width > 0, size.height > 0 else { return nil }
        let pixels = BackgroundImageStore.scaledSize(CGSize(width: size.width * scale, height: size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: pixels, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: pixels))
        }.jpegData(compressionQuality: 0.85)
    }
}
