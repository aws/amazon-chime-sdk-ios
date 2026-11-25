//
//  SettingsViewController.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import AmazonChimeSDK
import UIKit

/// Settings (spec 4.1) as a full-screen sheet: tabs General / Audio / Video / Captions (+ developer:
/// Meeting creation, Replica meeting, Attendee creation), rows generated from `DemoOptions`, and the
/// footer "Show developer options" switch, Reset (with Undo) and Done.
final class SettingsViewController: UIViewController {
    private let config: DemoConfig
    private weak var meeting: MeetingModel?
    private var tab: OptionGroup
    private let tabRow = UIStackView()
    private let rows = UIStackView()
    private let scroll = UIScrollView()
    private let developerSwitch = UISwitch()
    private var token: UUID?
    private var editing = false

    init(config: DemoConfig, meeting: MeetingModel?, initialTab: OptionGroup) {
        self.config = config
        self.meeting = meeting
        tab = initialTab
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
        token = config.addListener { [weak self] key in
            guard let self = self, !self.editing else { return }
            if key == .theme {
                self.overrideUserInterfaceStyle = MeetingModule.shared().root.overrideUserInterfaceStyle
            }
            self.render()
        }
        render()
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
            tabScroll.heightAnchor.constraint(equalToConstant: 40),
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
            group == .general || group == .video || DemoOptions.all.contains { $0.group == group && visible($0) }
        }
    }

    // MARK: Render

    private func render() {
        developerSwitch.isOn = config.bool(.developerMode)
        let tabs = visibleTabs()
        if !tabs.contains(tab) { tab = .general }
        tabRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for group in tabs {
            let button = UIButton(type: .system)
            button.setTitle(group.label, for: .normal)
            button.titleLabel?.font = Fonts.body(14, group == tab ? .semibold : .regular)
            button.setTitleColor(Palette.text, for: .normal)
            button.backgroundColor = group == tab ? Palette.surfaceActive : .clear
            button.layer.cornerRadius = Metrics.radiusS
            button.contentEdgeInsets = UIEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
            button.accessibilityTraits = group == tab ? [.button, .selected] : .button
            button.accessibilityIdentifier = "settingsTab\(group.rawValue)"
            button.addAction(UIAction { [weak self] _ in
                self?.tab = group
                self?.render()
            }, for: .touchUpInside)
            tabRow.addArrangedSubview(button)
        }
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for view in contributedRows(tab) {
            rows.addArrangedSubview(view)
        }
        // Rows without a section (live first, then join / create), then titled sections, in schema order.
        let specs = DemoOptions.all.filter { $0.group == tab && visible($0) }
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
        if tab == .general {
            rows.addArrangedSubview(generalActions())
        }
    }

    /// Feature rows ahead of the schema rows (device pickers on the Video tab arrive with the gallery).
    private func contributedRows(_ group: OptionGroup) -> [UIView] { [] }

    /// Background thumbnails (Images: Beach; Colors: seven swatches).
    private func backgroundGalleryRows() -> [UIView] { [] }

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

    /// One `.setting` row: label + help on the left, control on the right (segmented rows stack).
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
            toggle.accessibilityIdentifier = "setting-\(spec.param ?? spec.key.rawValue)"
            toggle.addAction(UIAction { [weak self, weak toggle] _ in
                guard let toggle = toggle else { return }
                self?.config.set(spec.key, bool: toggle.isOn)
            }, for: .valueChanged)
            control = toggle
        case let .select(choices, segmented):
            if segmented {
                let segments = UISegmentedControl(items: choices.map { $0.label })
                segments.selectedSegmentIndex = choices.firstIndex { $0.value == config.string(spec.key) } ?? 0
                segments.selectedSegmentTintColor = Palette.accentStrong
                segments.setTitleTextAttributes([.foregroundColor: UIColor.white], for: .selected)
                segments.accessibilityLabel = spec.label
                segments.addAction(UIAction { [weak self, weak segments] _ in
                    guard let index = segments?.selectedSegmentIndex else { return }
                    guard index >= 0, index < choices.count else { return }
                    self?.config.set(spec.key, text: choices[index].value)
                }, for: .valueChanged)
                control = segments
                stacked = true
            } else {
                let button = SelectButton(icon: nil)
                button.setValue(spec.label(forValue: config.string(spec.key)), accessibilityName: spec.label)
                button.accessibilityIdentifier = "setting-\(spec.param ?? spec.key.rawValue)"
                button.addAction(UIAction { [weak self] _ in self?.pick(spec, choices: choices) }, for: .touchUpInside)
                button.widthAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true
                control = button
            }
        case let .text(placeholder, _):
            let field = settingField(spec, placeholder: placeholder, numeric: false)
            control = field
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
        field.setPlaceholder(placeholder)
        field.accessibilityLabel = spec.label
        field.accessibilityIdentifier = "setting-\(spec.param ?? spec.key.rawValue)"
        field.keyboardType = numeric ? .numberPad : (spec.key == .serverUrl ? .URL : .default)
        field.returnKeyType = .done
        if numeric {
            field.widthAnchor.constraint(equalToConstant: 140).isActive = true
        }
        field.addAction(UIAction { [weak self] _ in self?.editing = true }, for: .editingDidBegin)
        let commit = UIAction { [weak self, weak field] _ in
            guard let self = self, let field = field else { return }
            self.editing = false
            let raw = (field.text ?? "").trimmingCharacters(in: .whitespaces)
            if let value = spec.parse(raw) {
                self.config.set(spec.key, value)
            } else {
                field.text = self.config.string(spec.key)
            }
            self.render()
        }
        field.addAction(commit, for: .editingDidEnd)
        field.addAction(UIAction { [weak field] _ in field?.resignFirstResponder() }, for: .editingDidEndOnExit)
        return field
    }

    private func pick(_ spec: OptionSpec, choices: [OptionChoice]) {
        let current = config.string(spec.key)
        let items: [SheetItem] = choices.map { choice -> SheetItem in
            SheetItem.action(SheetAction(choice.label, checked: choice.value == current) { [weak self] in
                self?.config.set(spec.key, text: choice.value)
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
