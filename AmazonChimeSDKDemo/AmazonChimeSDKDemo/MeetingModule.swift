//
//  MeetingModule.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import AmazonChimeSDK
import AVFoundation
import UIKit

let incomingCallKitDelayInSeconds = 10.0

/// App flow: one window, one screen at a time.
/// Join -> (permission cards) -> Device check -> Meeting -> Left, plus the two failure screens.
final class MeetingModule {
    private static var sharedInstance: MeetingModule?
    private let logger = ConsoleLogger(name: "MeetingModule")

    let config = DemoConfig(store: UserDefaults.standard)
    let backgroundImages = BackgroundImageStore(directory: BackgroundImageStore.appDirectory)
    let root = RootViewController()
    private(set) var activeMeeting: MeetingModel?
    private var meetings: [UUID: MeetingModel] = [:]
    /// What Rejoin needs from the meeting just left.
    private var lastLeft: (title: String, selfName: String, chimeMeetingId: String, joinResponse: JoinMeetingResponse,
                           wasMuted: Bool, wasVideoOn: Bool)?
    private var configToken: UUID?

    static func shared() -> MeetingModule {
        if sharedInstance == nil {
            sharedInstance = MeetingModule()
            // Initialize CallKit before the first outgoing / incoming call.
            _ = CallKitManager.shared()
        }
        return sharedInstance!
    }

    private init() {
        config.set(.backgroundImage, text: backgroundImages.selection(config.string(.backgroundImage)))
        configToken = config.addListener { [weak self] key in
            if key == .theme { self?.applyTheme() }
        }
    }

    var api: DemoApi { DemoApi(serverUrlOverride: config.string(.serverUrl)) }

    // MARK: Window

    /// The app window: sheets and dialogs are presented over it, so the theme goes on the window itself.
    private weak var appWindow: UIWindow?

    func install(in window: UIWindow) {
        appWindow = window
        window.rootViewController = root
        window.backgroundColor = Palette.bg
        applyTheme()
        showJoin()
    }

    func applyTheme() {
        let style: UIUserInterfaceStyle
        switch config.string(.theme) {
        case "dark": style = .dark
        case "light": style = .light
        default: style = .unspecified
        }
        appWindow?.overrideUserInterfaceStyle = style
        root.overrideUserInterfaceStyle = style
        ToastCenter.shared.setInterfaceStyle(style)
    }

    // MARK: Join

    func showJoin(focusName: Bool = false) {
        let join = JoinViewController(config: config)
        join.focusName = focusName
        join.onContinue = { [weak self, weak join] meeting, name, region in
            self?.continueFromJoin(meeting: meeting, name: name, region: region) { join?.setBusy(false) }
        }
        root.show(join)
    }

    /// `chimesdkdemo://join?m=...&region=...&name=...&<option params>` prefills the join screen.
    func handle(url: URL) -> Bool {
        guard url.scheme == "chimesdkdemo" else { return false }
        logger.info(msg: "[DEMO] Deep link \(url.absoluteString)")
        if activeMeeting != nil && root.current is MeetingViewController {
            ToastCenter.shared.show(Str.leaveToOpenLink, durationMs: 4000)
            return true
        }
        // A meeting that has not started yet (device check, permission prompt) is abandoned for the new link.
        if let pending = activeMeeting { discard(pending) }
        config.apply(queryItems: DemoConfig.queryItems(of: url))
        applyTheme()
        showJoin(focusName: true)
        return true
    }

    /// Joins through the demo server, or with Override join info when it is set.
    private func continueFromJoin(meeting: String, name: String, region: String, done: @escaping () -> Void) {
        config.meeting = meeting
        config.region = region
        if !name.isEmpty { config.rememberName(name) }
        if let override = JoinInfoOverride.parse(config.string(.joinInfoOverride)) {
            done()
            switch override {
            case let .failure(error):
                logger.error(msg: "[DEMO] \(error.message)")
                showFailed(title: Str.couldNotJoin, body: nil, error: error.message)
            case let .success(response):
                logger.info(msg: "[DEMO] Joining with Override join info")
                joined(response, meeting: JoinInfoOverride.meetingTitle(response), name: JoinInfoOverride.name(response))
            }
            return
        }
        let request = JoinRequest.from(config: config.snapshot, meeting: meeting, name: name, region: region)
        api.join(request) { [weak self] result in
            guard let self = self else { return }
            done()
            switch result {
            case let .failure(error):
                self.logger.error(msg: "[DEMO] Join request failed: \(error.message)")
                self.showFailed(title: Str.couldNotJoin, body: nil, error: error.message)
            case let .success(response):
                self.joined(response, meeting: meeting, name: name)
            }
        }
    }

    private func joined(_ response: JoinMeetingResponse, meeting: String, name: String) {
        let model = MeetingModel(meetingTitle: meeting, selfName: name, config: config, api: api, joinResponse: response)
        if !isKnownRegion(response.joinInfo.meeting.meeting.mediaRegion) {
            logger.info(msg: "[DEMO] Media region \(response.joinInfo.meeting.meeting.mediaRegion)")
        }
        config.region = response.joinInfo.meeting.meeting.mediaRegion
        meetings[model.uuid] = model
        afterAuthenticate(model)
    }

    private func isKnownRegion(_ code: String) -> Bool { DemoRegions.isKnown(code) }

    private func afterAuthenticate(_ model: MeetingModel) {
        switch model.callKitOption {
        case .incoming, .outgoing:
            startCallKit(model, muted: config.bool(.joinMuted),
                         cameraOn: config.bool(.cameraOnAtJoin) && Permissions.cameraStatus == .authorized)
        case .disabled:
            activeMeeting = model
            let microphone = model.audioDevicesOption.microphone
            if Permissions.needsPrompt(microphone: microphone) {
                root.show(PermissionViewController(mode: .ask) { [weak self] in self?.afterPermissions(model) })
                Permissions.requestBoth(microphone: microphone) { [weak self] in self?.afterPermissions(model) }
            } else {
                afterPermissions(model)
            }
        }
    }

    private var permissionHandled = Set<UUID>()

    private func afterPermissions(_ model: MeetingModel) {
        guard activeMeeting === model, !(root.current is DeviceCheckViewController) else { return }
        let microphone = model.audioDevicesOption.microphone
        if Permissions.needsPrompt(microphone: microphone) { return } // still waiting for the system prompts
        if microphone && Permissions.micDenied && Permissions.cameraDenied && !permissionHandled.contains(model.uuid) {
            permissionHandled.insert(model.uuid)
            root.show(PermissionViewController(mode: .blocked) { [weak self] in self?.showDeviceCheck(model) })
            return
        }
        showDeviceCheck(model)
    }

    private func showDeviceCheck(_ model: MeetingModel) {
        // This also discovers Bluetooth routes for the speaker list.
        configureAudioSession()
        let page = DeviceCheckViewController(model: model, config: config)
        page.onBack = { [weak self] in
            self?.discard(model)
            self?.showJoin(focusName: true)
        }
        page.onJoin = { [weak self] muted, cameraOn in
            self?.enterMeeting(model, muted: muted, cameraOn: cameraOn)
        }
        root.show(page)
    }

    private func enterMeeting(_ model: MeetingModel, muted: Bool, cameraOn: Bool) {
        activeMeeting = model
        let meetingScreen = MeetingViewController(model: model)
        model.onEnded = { [weak self, weak model] reason in
            guard let self = self, let model = model else { return }
            self.meetingEnded(model, reason: reason)
        }
        root.show(meetingScreen)
        model.start(muted: muted, cameraOn: cameraOn)
    }

    private func startCallKit(_ model: MeetingModel, muted: Bool, cameraOn: Bool) {
        guard let call = model.call else {
            showFailed(title: Str.couldNotJoin, body: nil, error: Str.callKitUnavailable)
            return
        }
        model.prepareCallKitStart(muted: muted, cameraOn: cameraOn)
        model.onEnded = { [weak self, weak model] reason in
            guard let self = self, let model = model else { return }
            self.meetingEnded(model, reason: reason)
        }
        // The call starts audio at once, so the microphone prompt is answered first.
        let requestMic: (@escaping (Bool) -> Void) -> Void =
            model.audioDevicesOption.microphone ? Permissions.requestMic : { $0(false) }
        requestMic { _ in
            switch model.callKitOption {
            case .incoming:
                let task = UIApplication.shared.beginBackgroundTask(expirationHandler: nil)
                ToastCenter.shared.show(Str.callKitIncomingSoon, durationMs: 5000)
                DispatchQueue.main.asyncAfter(deadline: .now() + incomingCallKitDelayInSeconds) {
                    CallKitManager.shared().reportNewIncomingCall(with: call)
                    UIApplication.shared.endBackgroundTask(task)
                }
            default:
                CallKitManager.shared().startOutgoingCall(with: call)
            }
        }
    }

    private func meetingEnded(_ model: MeetingModel, reason: LeaveReason) {
        meetings[model.uuid] = nil
        permissionHandled.remove(model.uuid)
        if activeMeeting === model { activeMeeting = nil }
        if case let .failedToJoin(message) = reason {
            showFailed(title: Str.unableToJoin, body: Str.unableToJoinBody, error: message)
            return
        }
        lastLeft = (model.meetingTitle, model.selfName, model.chimeMeetingId, model.joinResponse,
                    model.isMuted, model.isLocalVideoOn)
        showLeft(reason: reason, meeting: model.meetingTitle)
    }

    private func discard(_ model: MeetingModel) {
        model.videoModel.teardown()
        meetings[model.uuid] = nil
        permissionHandled.remove(model.uuid)
        if activeMeeting === model { activeMeeting = nil }
    }

    // MARK: End screens

    func showFailed(title: String, body: String?, error: String) {
        let meeting: String
        switch JoinInfoOverride.parse(config.string(.joinInfoOverride)) {
        case nil: meeting = config.meeting
        case let .success(response)?: meeting = JoinInfoOverride.meetingTitle(response)
        case .failure?: meeting = ""
        }
        let screen = StatusCardViewController(title: title, meeting: meeting, body: body,
                                              error: body == nil ? error : Str.errorLabel(error))
        screen.addButton(Str.backToJoin, style: .primary) { [weak self] in
            self?.config.meeting = ""
            self?.showJoin()
        }
        root.show(screen)
    }

    func showLeft(reason: LeaveReason, meeting: String) {
        let screen = StatusCardViewController(title: reason.title, meeting: meeting, body: nil, error: nil)
        screen.titleIdentifier = "textLeftTitle"
        screen.addButton(Str.backToStart, style: .ghost) { [weak self] in self?.showJoin(focusName: true) }
        if reason.canRejoin {
            screen.addButton(Str.rejoin, style: .primary) { [weak self, weak screen] in
                guard let screen = screen else { return }
                self?.rejoin(from: screen)
            }
        }
        root.show(screen)
    }

    /// Looks the meeting up first; gone -> "The meeting has ended"; else rejoins in place, reusing the
    /// attendee when the meeting ID is unchanged, skipping the device page and restoring mute and camera.
    /// A failed lookup keeps this screen so Rejoin can be tried again.
    /// With Override join info set, rejoins with it and skips the lookup.
    private func rejoin(from screen: StatusCardViewController) {
        guard let last = lastLeft else { return }
        screen.setButtonsEnabled(false)
        let api = self.api
        let rejoinWith: (JoinMeetingResponse) -> Void = { [weak self] response in
            guard let self = self else { return }
            let model = MeetingModel(meetingTitle: last.title, selfName: last.selfName, config: self.config,
                                     api: api, joinResponse: response)
            self.meetings[model.uuid] = model
            if model.call != nil {
                self.startCallKit(model, muted: last.wasMuted, cameraOn: last.wasVideoOn)
            } else {
                self.enterMeeting(model, muted: last.wasMuted, cameraOn: last.wasVideoOn)
            }
        }
        if let override = JoinInfoOverride.parse(config.string(.joinInfoOverride)) {
            switch override {
            case let .success(response):
                rejoinWith(response)
            case let .failure(error):
                screen.setButtonsEnabled(true)
                ToastCenter.shared.show(Str.failed(Str.contextRejoin, error.message))
            }
            return
        }
        api.lookup(last.title) { [weak self] lookup in
            guard let self = self else { return }
            guard let lookup = lookup else {
                screen.setButtonsEnabled(true)
                ToastCenter.shared.show(Str.demoServerUnreachable)
                return
            }
            guard lookup.exists else {
                self.showLeft(reason: .ended, meeting: last.title)
                return
            }
            if lookup.meetingId == last.chimeMeetingId {
                rejoinWith(last.joinResponse)
                return
            }
            let request = JoinRequest.from(config: self.config.snapshot, meeting: last.title, name: last.selfName,
                                           region: lookup.mediaRegion ?? self.config.region)
            api.join(request) { result in
                switch result {
                case let .success(response):
                    rejoinWith(response)
                case let .failure(error):
                    screen.setButtonsEnabled(true)
                    ToastCenter.shared.show(Str.failed(Str.contextRejoin, error.message))
                }
            }
        }
    }

    // MARK: Settings

    /// `devices`: the meeting whose microphone, speaker and camera Settings shows (the device page passes
    /// its meeting before join; in the meeting it is `meeting`).
    func presentSettings(from presenter: UIViewController, tab: OptionGroup = .general, meeting: MeetingModel? = nil,
                         devices: MeetingModel? = nil) {
        let settings = SettingsViewController(config: config, meeting: meeting, devices: devices ?? meeting, initialTab: tab)
        presenter.topmostPresented().present(settings, animated: true)
    }

    // MARK: CallKit (CallKitManager calls these)

    func getMeeting(with uuid: UUID) -> MeetingModel? {
        meetings[uuid]
    }

    func joinMeeting(_ meeting: MeetingModel, completion: @escaping (Bool) -> Void) {
        activeMeeting = meeting
        meeting.onEnded = { [weak self, weak meeting] reason in
            guard let self = self, let meeting = meeting else { return }
            self.meetingEnded(meeting, reason: reason)
        }
        root.show(MeetingViewController(model: meeting))
        completion(true)
    }

    func endActiveMeeting(completion: @escaping () -> Void) {
        activeMeeting?.leave()
        completion()
    }

    /// The app is being terminated: stops every meeting, waits up to 2 s for the SDK to report the stop so the
    /// others see you leave at once, and ends the CallKit calls.
    func leaveBeforeTermination() {
        let models = Array(meetings.values)
        models.forEach { $0.stopNow() }
        _ = RunLoop.main.run(until: { models.allSatisfy { $0.hasEnded } }, timeout: 2)
        for call in models.compactMap({ $0.call }) {
            CallKitManager.shared().reportCallEndedFromRemote(with: call, reason: .remoteEnded)
        }
    }

    // MARK: Audio session

    func configureAudioSession() {
        let audioSession = AVAudioSession.sharedInstance()
        do {
            if audioSession.category != .playAndRecord {
                #if compiler(>=6.2)
                try audioSession.setCategory(AVAudioSession.Category.playAndRecord, options: .allowBluetoothHFP)
                #else
                try audioSession.setCategory(AVAudioSession.Category.playAndRecord, options: .allowBluetooth)
                #endif
                try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
            }
            if audioSession.mode != .voiceChat {
                try audioSession.setMode(.voiceChat)
            }
        } catch {
            logger.error(msg: "Error configuring AVAudioSession: \(error.localizedDescription)")
        }
    }
}

/// Holds the current screen; swaps screens with a short cross-fade.
final class RootViewController: UIViewController {
    private(set) var current: UIViewController?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Palette.bg
    }

    override var childForStatusBarStyle: UIViewController? { current }
    override var childForHomeIndicatorAutoHidden: UIViewController? { current }

    func show(_ controller: UIViewController) {
        let old = current
        // A sheet or dialog over the old screen goes with it.
        if presentedViewController != nil {
            dismiss(animated: false)
        }
        addChild(controller)
        controller.view.frame = view.bounds
        controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        controller.view.alpha = 0
        view.addSubview(controller.view)
        controller.didMove(toParent: self)
        current = controller
        old?.willMove(toParent: nil)
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.2, animations: {
            controller.view.alpha = 1
            old?.view.alpha = 0
        }, completion: { _ in
            old?.view.removeFromSuperview()
            old?.removeFromParent()
        })
        setNeedsStatusBarAppearanceUpdate()
        UIAccessibility.post(notification: .screenChanged, argument: controller.view)
    }
}
