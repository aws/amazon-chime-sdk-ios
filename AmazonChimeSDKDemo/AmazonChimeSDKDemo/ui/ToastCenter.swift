//
//  ToastCenter.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import UIKit

/// Toast stack: top of the screen, newest at the bottom, optional action buttons
/// and a dismiss X; 8 s by default, 0 = until dismissed. Lives in its own pass-through window so it
/// stays above sheets and dialogs.
final class ToastCenter {
    static let shared = ToastCenter()

    struct Action {
        let title: String
        let handler: () -> Void
    }

    private var window: PassThroughWindow?
    private let stack = UIStackView()
    private static let duration: TimeInterval = 0.25

    private init() {}

    private func ensureWindow() -> UIStackView {
        if window == nil {
            let window = PassThroughWindow(frame: UIScreen.main.bounds)
            window.windowLevel = .alert + 1
            window.backgroundColor = .clear
            let root = PassThroughViewController()
            window.rootViewController = root
            stack.axis = .vertical
            stack.spacing = Metrics.space2
            stack.translatesAutoresizingMaskIntoConstraints = false
            root.view.addSubview(stack)
            let width = stack.widthAnchor.constraint(equalToConstant: 400)
            width.priority = .defaultHigh
            NSLayoutConstraint.activate([
                stack.topAnchor.constraint(equalTo: root.view.safeAreaLayoutGuide.topAnchor, constant: Metrics.space2),
                stack.centerXAnchor.constraint(equalTo: root.view.centerXAnchor),
                stack.leadingAnchor.constraint(greaterThanOrEqualTo: root.view.leadingAnchor, constant: Metrics.space2),
                width,
            ])
            window.isHidden = false
            self.window = window
        }
        return stack
    }

    /// Theme of the app window, so toasts follow Appearance.
    func setInterfaceStyle(_ style: UIUserInterfaceStyle) {
        window?.overrideUserInterfaceStyle = style
    }

    @discardableResult
    func show(_ message: String, durationMs: Int = 8000, actions: [Action] = []) -> ToastView {
        let stack = ensureWindow()
        if let appWindow = UIApplication.shared.windows.first(where: { !($0 is PassThroughWindow) }) {
            window?.overrideUserInterfaceStyle = appWindow.overrideUserInterfaceStyle
            // The app window's scene and size (an iPad window can be narrower than the screen).
            if window?.windowScene !== appWindow.windowScene { window?.windowScene = appWindow.windowScene }
            window?.frame = appWindow.frame
        }
        let toast = ToastView(message: message, actions: actions)
        toast.onDismiss = { [weak toast] in toast.map { self.remove($0) } }
        toast.alpha = 0
        toast.transform = CGAffineTransform(translationX: 0, y: -6)
        stack.addArrangedSubview(toast)
        UIView.animate(withDuration: ToastCenter.duration, delay: 0, options: .curveEaseOut) {
            toast.alpha = 1
            toast.transform = .identity
        }
        UIAccessibility.post(notification: .announcement, argument: message)
        // A VoiceOver user may not reach the toast's button in time: it stays until dismissed.
        let keep = UIAccessibility.isVoiceOverRunning && !actions.isEmpty
        if durationMs > 0 && !keep {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(durationMs)) { [weak toast] in
                toast.map { self.remove($0) }
            }
        }
        return toast
    }

    func remove(_ toast: ToastView) {
        guard toast.superview != nil, !toast.isRemoving else { return }
        toast.isRemoving = true
        UIView.animate(withDuration: ToastCenter.duration, delay: 0, options: .curveEaseOut, animations: {
            toast.alpha = 0
            toast.transform = CGAffineTransform(translationX: 0, y: -6)
        }, completion: { _ in
            toast.removeFromSuperview()
        })
    }

    func clearAll() {
        for view in stack.arrangedSubviews {
            view.removeFromSuperview()
        }
    }
}

final class ToastView: CardView {
    var onDismiss: (() -> Void)?
    var isRemoving = false

    init(message: String, actions: [ToastCenter.Action]) {
        super.init(frame: .zero)
        layer.cornerRadius = Metrics.radiusM
        let label = UILabel.make(message, font: Fonts.body(14), lines: 0)
        label.accessibilityIdentifier = "toastMessage"
        let row = UIStackView(arrangedSubviews: [label])
        row.alignment = .center
        row.spacing = Metrics.space2
        for action in actions {
            let button = DemoButton(action.title, style: .primary, small: true)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            button.addAction(UIAction { [weak self] _ in
                action.handler()
                self?.onDismiss?()
            }, for: .touchUpInside)
            row.addArrangedSubview(button)
        }
        let close = IconButton(Icon.close(16), label: Str.dismiss, size: 28, tint: Palette.textMuted)
        close.addAction(UIAction { [weak self] _ in self?.onDismiss?() }, for: .touchUpInside)
        row.addArrangedSubview(close)
        addSubview(row)
        row.pinEdges(to: self, insets: UIEdgeInsets(top: 8, left: 14, bottom: 8, right: 8))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

/// A window that only takes touches that land on its content.
final class PassThroughWindow: UIWindow {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let view = super.hitTest(point, with: event)
        return view === rootViewController?.view ? nil : view
    }
}

private final class PassThroughViewController: UIViewController {
    override func loadView() {
        view = UIView()
        view.backgroundColor = .clear
    }
}
