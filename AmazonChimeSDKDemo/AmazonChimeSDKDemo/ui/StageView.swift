//
//  StageView.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import AmazonChimeSDK
import UIKit

/// The stage (spec 3.4): video and avatar tiles laid out by `StagePlan` (featured / side tiles,
/// floating self tile in a 1:1 call, equal grid), pagination arrows and the empty state.
final class StageView: UIView {
    weak var model: MeetingModel?
    var onTileMenu: ((String) -> Void)?
    var onEmptyTap: (() -> Void)?
    /// Extra bottom inset while the dock covers the stage.
    var bottomInset: CGFloat = 0 { didSet { setNeedsLayout() } }
    var showAttendeeIds = false

    private let scroll = UIScrollView()
    private var tiles: [String: StageTileView] = [:]
    private var plan = StagePlan.empty
    private let emptyState = UIStackView()
    private let prevButton = DemoButton(nil, style: .scrim, icon: Icon.chevronLeft(18))
    private let nextButton = DemoButton(nil, style: .scrim, icon: Icon.chevronRight(18))

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Palette.bgSunken
        clipsToBounds = true
        scroll.showsVerticalScrollIndicator = false
        scroll.alwaysBounceVertical = false
        addSubview(scroll)
        let icon = UIImageView(image: Icon.users(40)?.withRenderingMode(.alwaysTemplate))
        icon.tintColor = Palette.textMuted
        icon.contentMode = .center
        emptyState.axis = .vertical
        emptyState.spacing = Metrics.space2
        emptyState.alignment = .center
        emptyState.addArrangedSubview(icon)
        emptyState.addArrangedSubview(UILabel.make(Str.noOneHasCamera, font: Fonts.body(), color: Palette.textMuted,
                                                   lines: 0, align: .center))
        emptyState.isHidden = true
        addSubview(emptyState)
        for (button, label) in [(prevButton, Str.previousPage), (nextButton, Str.nextPage)] {
            button.accessibilityLabel = label
            button.isHidden = true
            addSubview(button)
        }
        prevButton.accessibilityIdentifier = "buttonPreviousPage"
        nextButton.accessibilityIdentifier = "buttonNextPage"
        prevButton.addAction(UIAction { [weak self] _ in self?.model?.previousPage() }, for: .touchUpInside)
        nextButton.addAction(UIAction { [weak self] _ in self?.model?.nextPage() }, for: .touchUpInside)
        let tap = UITapGestureRecognizer(target: self, action: #selector(backgroundTapped(_:)))
        tap.cancelsTouchesInView = false
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func backgroundTapped(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: self)
        let hit = hitTest(point, with: nil)
        if hit is UIControl { return }
        onEmptyTap?()
    }

    var isCompact: Bool { traitCollection.horizontalSizeClass == .compact || bounds.width <= 600 }

    // MARK: Render

    func render() {
        guard let model = model else { return }
        plan = model.plan
        let wanted = Set(plan.items.map { $0.attendeeId })
        for (id, tile) in tiles where !wanted.contains(id) {
            if let tileId = tile.boundTileId {
                model.unbind(tileId: tileId)
            }
            tile.removeFromSuperview()
            tiles.removeValue(forKey: id)
        }
        for item in plan.items {
            let tile: StageTileView
            if let existing = tiles[item.attendeeId] {
                tile = existing
            } else {
                tile = StageTileView(attendeeId: item.attendeeId)
                tile.onMenu = { [weak self] id in self?.onTileMenu?(id) }
                tiles[item.attendeeId] = tile
                scroll.addSubview(tile)
            }
            tile.kind = item.kind
            update(tile, model: model)
        }
        emptyState.isHidden = !plan.showEmptyState
        prevButton.isHidden = !plan.hasPreviousPage
        nextButton.isHidden = !plan.hasNextPage
        setNeedsLayout()
    }

    /// Cheap refresh of levels, mute, hands and speaking outlines (no relayout).
    func refreshStatus() {
        guard let model = model else { return }
        for tile in tiles.values {
            update(tile, model: model, bindVideo: false)
        }
    }

    private func update(_ tile: StageTileView, model: MeetingModel, bindVideo: Bool = true) {
        let id = tile.attendeeId
        let base = AttendeeLook.baseAttendeeId(id)
        let isContent = AttendeeLook.isContent(attendeeId: id)
        let isLocal = id == model.localAttendeeId
        let entry = model.roster[base]
        var name = model.name(of: id)
        if name.isEmpty { name = "?" }
        let nameplate = name + (isContent ? Str.contentSuffix : (isLocal ? Str.youSuffix : ""))
        let state = model.tile(for: id)
        var paused: String?
        if let state = state {
            if model.pausedByPolicy.contains(state.tileId) {
                paused = Str.pausedLowBandwidth
            } else if model.pausedByUser.contains(state.tileId) {
                paused = Str.paused
            }
        }
        tile.configure(name: name, nameplate: nameplate, hue: AttendeeLook.hue(base),
                       muted: !isContent && (entry?.muted ?? false),
                       handRaised: !isContent && (entry?.handRaised ?? false),
                       pinned: model.pinned == id,
                       signal: isContent ? .high : (entry?.signal ?? .high),
                       speaking: !isContent && model.speaking.contains(base),
                       paused: paused,
                       reaction: model.reactions[base],
                       featured: plan.featured == id,
                       showMenu: tile.kind == .video,
                       attendeeIdLabel: showAttendeeIds ? id : nil,
                       isContent: isContent)
        guard bindVideo else { return }
        if tile.kind == .video, let state = state {
            if tile.boundTileId != state.tileId {
                if let old = tile.boundTileId { model.unbind(tileId: old) }
                model.bind(tile.renderView, tileId: state.tileId)
                tile.boundTileId = state.tileId
            }
            tile.renderView.contentMode = isContent ? .scaleAspectFit : .scaleAspectFill
            tile.renderView.mirror = isLocal && model.videoModel.isFrontCamera && model.config.bool(.mirrorSelfView)
        } else if let old = tile.boundTileId {
            model.unbind(tileId: old)
            tile.boundTileId = nil
            tile.renderView.resetImage()
        }
    }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        scroll.frame = bounds
        let compact = isCompact
        let gap: CGFloat = compact ? 2 : 4
        let area = CGRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - bottomInset))
        let items = plan.items
        let featuredId = plan.featured
        var frames: [String: CGRect] = [:]
        var contentHeight = area.height
        var pipId: String?

        switch plan.arrangement {
        case .alone:
            if let id = featuredId ?? items.first?.attendeeId { frames[id] = area }
        case .pip:
            let local = items.first { $0.attendeeId == model?.localAttendeeId }?.attendeeId
            pipId = local
            if let id = featuredId ?? items.first(where: { $0.attendeeId != local })?.attendeeId {
                frames[id] = area
            }
        case .featured:
            let others = items.map { $0.attendeeId }.filter { $0 != featuredId }
            if area.width > area.height && !compact || area.width > area.height * 1.2 {
                // Wide: featured left, side column on the right.
                let sideWidth = max(160, area.width * 0.22)
                if let id = featuredId { frames[id] = CGRect(x: 0, y: 0, width: area.width - sideWidth - gap, height: area.height) }
                let tileHeight = sideWidth * 9 / 16
                let total = CGFloat(others.count) * (tileHeight + gap) - gap
                var y = max(0, (area.height - total) / 2)
                for id in others {
                    frames[id] = CGRect(x: area.width - sideWidth, y: y, width: sideWidth, height: tileHeight)
                    y += tileHeight + gap
                }
                contentHeight = max(area.height, y)
            } else {
                // Phone: featured full width on top, the rest in rows of >= 120 pt wide, >= 96 pt high tiles.
                let featuredHeight = others.isEmpty ? area.height : area.height * 0.66
                if let id = featuredId { frames[id] = CGRect(x: 0, y: 0, width: area.width, height: featuredHeight) }
                let cols = max(1, min(others.count, Int((area.width + gap) / (120 + gap))))
                let rows = Int(ceil(Double(others.count) / Double(cols)))
                let available = area.height - featuredHeight - gap
                let rowHeight = max(96, rows > 0 ? (available - CGFloat(rows - 1) * gap) / CGFloat(rows) : 0)
                let cellWidth = (area.width - CGFloat(cols - 1) * gap) / CGFloat(cols)
                for (index, id) in others.enumerated() {
                    let row = index / cols, col = index % cols
                    frames[id] = CGRect(x: CGFloat(col) * (cellWidth + gap),
                                        y: featuredHeight + gap + CGFloat(row) * (rowHeight + gap),
                                        width: cellWidth, height: rowHeight)
                }
                contentHeight = max(area.height, featuredHeight + gap + CGFloat(rows) * (rowHeight + gap))
            }
        case let .grid(cols, rows):
            let portraitPhone = compact && area.height > area.width
            let useCols = portraitPhone ? plan.phoneCols : cols
            let useRows = portraitPhone ? Int(ceil(Double(items.count) / Double(max(1, useCols)))) : rows
            let cellWidth = (area.width - CGFloat(useCols - 1) * gap) / CGFloat(max(1, useCols))
            var cellHeight = (area.height - CGFloat(useRows - 1) * gap) / CGFloat(max(1, useRows))
            if portraitPhone { cellHeight = max(140, cellHeight) }
            for (index, item) in items.enumerated() {
                let row = index / max(1, useCols), col = index % max(1, useCols)
                frames[item.attendeeId] = CGRect(x: CGFloat(col) * (cellWidth + gap), y: CGFloat(row) * (cellHeight + gap),
                                                 width: cellWidth, height: cellHeight)
            }
            contentHeight = max(area.height, CGFloat(useRows) * (cellHeight + gap) - gap)
        }

        scroll.contentSize = CGSize(width: area.width, height: contentHeight)
        scroll.contentInset.bottom = bottomInset
        for (id, tile) in tiles {
            tile.cornerRadius = compact ? 0 : Metrics.radiusM
            if id == pipId {
                if tile.superview !== self { addSubview(tile) }
                let width = min(280, max(120, area.width * 0.28))
                let portrait = area.height > area.width
                let height = portrait ? width * 4 / 3 : width * 9 / 16
                tile.frame = CGRect(x: area.width - width - 10, y: area.height - height - 10, width: width, height: height)
                tile.cornerRadius = Metrics.radiusS
                tile.layer.shadowOpacity = 0.35
                tile.isHidden = false
                bringSubviewToFront(tile)
            } else if let frame = frames[id] {
                if tile.superview !== scroll { scroll.addSubview(tile) }
                tile.layer.shadowOpacity = 0
                tile.frame = frame
                tile.isHidden = false
            } else {
                tile.isHidden = true
            }
        }
        let emptySize = emptyState.systemLayoutSizeFitting(CGSize(width: area.width - 48, height: area.height))
        emptyState.frame = CGRect(x: (area.width - emptySize.width) / 2, y: (area.height - emptySize.height) / 2,
                                  width: emptySize.width, height: emptySize.height)
        prevButton.frame = CGRect(x: 8, y: area.height / 2 - 32, width: 36, height: 64)
        nextButton.frame = CGRect(x: area.width - 44, y: area.height / 2 - 32, width: 36, height: 64)
        bringSubviewToFront(prevButton)
        bringSubviewToFront(nextButton)
    }

    /// Floating reaction (spec 3.6): rises from the bottom of the stage at a random x, 2.6 s.
    func floatReaction(_ emoji: String, sender: String) {
        let label = UILabel.make(emoji, font: Fonts.body(32), align: .center)
        let name = UILabel.make(sender, font: Fonts.body(11, .semibold), color: .white, align: .center)
        name.shadowColor = UIColor(white: 0, alpha: 0.6)
        name.shadowOffset = CGSize(width: 0, height: 1)
        let stack = UIStackView(arrangedSubviews: [label, name])
        stack.axis = .vertical
        stack.alignment = .center
        stack.isUserInteractionEnabled = false
        stack.isAccessibilityElement = false
        let size = stack.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        let x = bounds.width * CGFloat.random(in: 0.1 ... 0.9) - size.width / 2
        let bottom = bounds.height - bottomInset - 8
        stack.frame = CGRect(x: x, y: bottom - size.height, width: size.width, height: size.height)
        stack.alpha = 0
        stack.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
        addSubview(stack)
        let rise = (bounds.height - bottomInset) * 0.6
        UIView.animateKeyframes(withDuration: 2.6, delay: 0, options: [.calculationModeCubic], animations: {
            UIView.addKeyframe(withRelativeStartTime: 0, relativeDuration: 0.1) { stack.alpha = 1 }
            UIView.addKeyframe(withRelativeStartTime: 0, relativeDuration: 1) {
                stack.transform = CGAffineTransform(translationX: 0, y: -rise).scaledBy(x: 1.1, y: 1.1)
            }
            UIView.addKeyframe(withRelativeStartTime: 0.6, relativeDuration: 0.4) { stack.alpha = 0 }
        }, completion: { _ in stack.removeFromSuperview() })
    }

    func teardown() {
        guard let model = model else { return }
        for tile in tiles.values {
            if let tileId = tile.boundTileId { model.unbind(tileId: tileId) }
        }
        tiles.removeAll()
    }
}

/// One tile: video (bound render view) or camera-off avatar, with the nameplate overlay.
final class StageTileView: UIView {
    let attendeeId: String
    let renderView = DefaultVideoRenderView()
    var boundTileId: Int?
    var kind: StageItemKind = .avatar { didSet { applyKind() } }
    var onMenu: ((String) -> Void)?

    private let avatarCircle = UIView()
    private let initialsLabel = UILabel.make(nil, font: Fonts.body(28, .semibold), color: .white, align: .center)
    private let avatarRing = UIView()
    private let gradient = CAGradientLayer()
    private let nameLabel = UILabel.make(nil, font: Fonts.body(13, .semibold), color: .white)
    private let icons = UIStackView()
    private let pausedLabel = UILabel.make(nil, font: Fonts.body(12), color: Palette.warning)
    private let reactionLabel = UILabel.make(nil, font: Fonts.body(28), align: .center)
    private let idLabel = UILabel.make(nil, font: Fonts.mono(10), color: UIColor(white: 1, alpha: 0.7))
    private let menuButton = DemoButton(nil, style: .scrim, icon: Icon.ellipsisVertical(14))
    private var speaking = false
    private var featured = false

    var cornerRadius: CGFloat = Metrics.radiusM {
        didSet { layer.cornerRadius = cornerRadius; contentClip.layer.cornerRadius = cornerRadius }
    }
    private let contentClip = UIView()

    init(attendeeId: String) {
        self.attendeeId = attendeeId
        super.init(frame: .zero)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowRadius = 12
        layer.shadowOffset = CGSize(width: 0, height: 8)
        contentClip.backgroundColor = Palette.tileBg
        contentClip.clipsToBounds = true
        contentClip.layer.cornerRadius = cornerRadius
        addSubview(contentClip)
        renderView.contentMode = .scaleAspectFill
        renderView.clipsToBounds = true
        contentClip.addSubview(renderView)
        avatarRing.layer.borderColor = Palette.success.cgColor
        avatarRing.layer.borderWidth = 3
        avatarRing.isHidden = true
        contentClip.addSubview(avatarRing)
        avatarCircle.addSubview(initialsLabel)
        contentClip.addSubview(avatarCircle)
        gradient.colors = [UIColor.clear.cgColor, UIColor(white: 0, alpha: 0.55).cgColor]
        gradient.locations = [0.65, 1]
        contentClip.layer.addSublayer(gradient)
        nameLabel.shadowColor = UIColor(white: 0, alpha: 0.6)
        nameLabel.shadowOffset = CGSize(width: 0, height: 1)
        nameLabel.lineBreakMode = .byTruncatingTail
        icons.spacing = 4
        icons.alignment = .center
        let plate = UIStackView(arrangedSubviews: [nameLabel, icons, pausedLabel])
        plate.spacing = 6
        plate.alignment = .center
        plate.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        contentClip.addSubview(plate)
        reactionLabel.translatesAutoresizingMaskIntoConstraints = false
        contentClip.addSubview(reactionLabel)
        idLabel.translatesAutoresizingMaskIntoConstraints = false
        contentClip.addSubview(idLabel)
        menuButton.layer.cornerRadius = 14
        menuButton.contentEdgeInsets = .zero
        menuButton.accessibilityLabel = Str.videoTileOptions
        menuButton.translatesAutoresizingMaskIntoConstraints = false
        menuButton.addAction(UIAction { [weak self] _ in
            guard let self = self else { return }
            self.onMenu?(self.attendeeId)
        }, for: .touchUpInside)
        addSubview(menuButton)
        NSLayoutConstraint.activate([
            plate.leadingAnchor.constraint(equalTo: contentClip.leadingAnchor, constant: 8),
            plate.trailingAnchor.constraint(lessThanOrEqualTo: contentClip.trailingAnchor, constant: -8),
            plate.bottomAnchor.constraint(equalTo: contentClip.bottomAnchor, constant: -8),
            reactionLabel.topAnchor.constraint(equalTo: contentClip.topAnchor, constant: 8),
            reactionLabel.trailingAnchor.constraint(equalTo: contentClip.trailingAnchor, constant: -44),
            idLabel.topAnchor.constraint(equalTo: contentClip.topAnchor, constant: 6),
            idLabel.leadingAnchor.constraint(equalTo: contentClip.leadingAnchor, constant: 8),
            idLabel.trailingAnchor.constraint(lessThanOrEqualTo: reactionLabel.leadingAnchor, constant: -4),
            menuButton.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            menuButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            menuButton.widthAnchor.constraint(equalToConstant: 28),
            menuButton.heightAnchor.constraint(equalToConstant: 28),
        ])
        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(longPressed(_:)))
        addGestureRecognizer(longPress)
        isAccessibilityElement = false
        contentClip.isAccessibilityElement = true
        accessibilityElements = [contentClip, menuButton]
        applyKind()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func longPressed(_ gesture: UILongPressGestureRecognizer) {
        if gesture.state == .began && kind == .video {
            onMenu?(attendeeId)
        }
    }

    private func applyKind() {
        renderView.isHidden = kind != .video
        avatarCircle.isHidden = kind != .avatar
        avatarRing.isHidden = kind != .avatar || !speaking
        setNeedsLayout()
    }

    // swiftlint:disable:next function_parameter_count
    func configure(name: String, nameplate: String, hue: Int, muted: Bool, handRaised: Bool, pinned: Bool,
                   signal: SignalStrength, speaking: Bool, paused: String?, reaction: String?, featured: Bool,
                   showMenu: Bool, attendeeIdLabel: String?, isContent: Bool) {
        self.speaking = speaking
        self.featured = featured
        nameLabel.text = nameplate
        initialsLabel.text = AttendeeLook.initials(name)
        avatarCircle.backgroundColor = Palette.avatar(hue: hue)
        contentClip.backgroundColor = isContent ? .black : Palette.tileBg
        icons.arrangedSubviews.forEach { $0.removeFromSuperview() }
        func addIcon(_ image: UIImage?, _ label: String) {
            let view = UIImageView(image: image?.withRenderingMode(.alwaysTemplate))
            view.tintColor = .white
            view.accessibilityLabel = label
            icons.addArrangedSubview(view)
        }
        var status: [String] = []
        if muted { addIcon(Icon.micOff(14), Str.muted); status.append(Str.muted) }
        if handRaised { addIcon(Icon.hand(14), Str.handRaised); status.append(Str.handRaised) }
        if kind == .video && pinned { addIcon(Icon.pin(14), Str.pinToStage); status.append(Str.pinToStage) }
        if kind == .video && signal == .none {
            addIcon(Icon.wifiOff(14), Str.connectionLost)
            status.append(Str.connectionLost)
        } else if kind == .video && signal == .low {
            addIcon(Icon.wifiLow(14), Str.weakConnectionShort)
            status.append(Str.weakConnectionShort)
        }
        icons.isHidden = icons.arrangedSubviews.isEmpty
        pausedLabel.text = kind == .video ? paused : nil
        pausedLabel.isHidden = pausedLabel.text == nil
        renderView.alpha = paused == nil ? 1 : 0.5
        reactionLabel.text = reaction
        idLabel.text = attendeeIdLabel
        idLabel.isHidden = attendeeIdLabel == nil
        menuButton.isHidden = !showMenu
        contentClip.layer.borderColor = Palette.success.cgColor
        contentClip.layer.borderWidth = kind == .video && speaking ? 2 : 0
        avatarRing.isHidden = kind != .avatar || !speaking
        let label = kind == .avatar ? Str.cameraOffTile(nameplate) : nameplate
        contentClip.accessibilityLabel = ([label] + status + (paused.map { [$0] } ?? [])).joined(separator: ", ")
        // The old demo's identifier, kept for the existing UI tests.
        contentClip.accessibilityIdentifier = "\(name) VideoTile"
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        contentClip.frame = bounds
        renderView.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        CATransaction.commit()
        let base = min(bounds.width, bounds.height)
        let diameter = featured ? min(200, max(96, bounds.width * 0.2)) : min(112, max(40, base * 0.45))
        avatarCircle.frame = CGRect(x: (bounds.width - diameter) / 2, y: (bounds.height - diameter) / 2 - 8,
                                    width: diameter, height: diameter)
        avatarCircle.layer.cornerRadius = diameter / 2
        initialsLabel.frame = avatarCircle.bounds
        initialsLabel.font = Fonts.body(max(16, min(72, diameter * 0.38)), .semibold)
        let ring = diameter + 12
        avatarRing.frame = CGRect(x: avatarCircle.center.x - ring / 2, y: avatarCircle.center.y - ring / 2,
                                  width: ring, height: ring)
        avatarRing.layer.cornerRadius = ring / 2
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: cornerRadius).cgPath
    }
}
