//
//  MeetingModel.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import AmazonChimeSDK
import AVFoundation
import UIKit

enum LeaveReason: Equatable {
    case left, ended, removed, disconnected
    /// The session stopped before audio ever started (the "Unable to join meeting" screen).
    case failedToJoin(String)

    var title: String {
        switch self {
        case .left: return Str.leftMeeting
        case .ended: return Str.meetingHasEnded
        case .removed: return Str.removedFromMeeting
        case .disconnected, .failedToJoin: return Str.disconnectedFromMeeting
        }
    }

    var canRejoin: Bool { self == .left || self == .disconnected }
}

enum ConnectionQuality { case good, poor, reconnecting }

struct RosterEntry {
    let attendeeId: String
    var name: String
    var muted = false
    var level: Double = 0
    var signal: SignalStrength = .high
    var handRaised = false

    var isContent: Bool { AttendeeLook.isContent(attendeeId: attendeeId) }
}

struct ChatEntry {
    let senderId: String
    let senderName: String
    let text: String
    let timestampMs: Int64
    let isSelf: Bool
}

struct TranscriptLine {
    let key: String
    let attendeeId: String
    let speaker: String
    var text: String
    var lowConfidenceWords: [String]
    var entityWords: [String]
    var isPartial: Bool
    var language: String?
}

enum TranscriptEntry {
    case status(String)
    case line(TranscriptLine)
}

enum MeetingEvent {
    case roster, stage, levels, mute, localVideo, connection, chat, hands, transcript, transcription
    case metrics, share, promotion, started, timer
    case reaction(attendeeId: String, emoji: String, sender: String)
}

/// One meeting: owns the `DefaultMeetingSession`, observes every SDK callback and keeps the state the
/// meeting screen renders (roster, stage, chat, reactions, captions, connection). UI binds via `onEvent`.
final class MeetingModel: NSObject {
    // Dependencies
    let meetingTitle: String
    let selfName: String
    let config: DemoConfig
    let api: DemoApi
    let joinResponse: JoinMeetingResponse
    let configuration: MeetingSessionConfiguration
    let audioVideoConfig: AudioVideoConfiguration
    /// The Audio devices option: the current setting until audio starts (the device page links to it), then the
    /// one the meeting joined with.
    var audioDevicesOption: AudioDevicesOption { joinedAudioDevices ?? AudioDevicesOption(config.snapshot) }
    private var joinedAudioDevices: AudioDevicesOption?
    let callKitOption: CallKitOption
    let logger: ConsoleLogger
    let postLogger: PostLogger
    lazy var session = DefaultMeetingSession(configuration: configuration, logger: logger)
    var audioVideo: AudioVideoFacade { session.audioVideo }
    lazy var videoModel = VideoModel(eventAnalyticsController: session.eventAnalyticsController, logger: logger)
    lazy var screenShareModel = ScreenShareModel(meetingSessionConfig: configuration, contentShareController: session.audioVideo)
    let uuid = UUID()
    var call: Call?
    let activeSpeakerObserverId = UUID().uuidString

    var onEvent: ((MeetingEvent) -> Void)?
    var onEnded: ((LeaveReason) -> Void)?

    // Roster and stage
    private(set) var roster: [String: RosterEntry] = [:]
    private(set) var joinOrder: [String] = []
    private var remoteSources: [String: RemoteVideoSource] = [:]
    private var subscribed: [String: TileSubscription] = [:]
    private var tileChoices = TileVideoChoices()
    private(set) var remoteTiles: [String: VideoTileState] = [:]
    private(set) var localTile: VideoTileState?
    private(set) var pausedByUser = Set<Int>()
    private(set) var pausedByPolicy = Set<Int>()
    private(set) var reactions: [String: String] = [:]
    private var reactionClearWork: [String: DispatchWorkItem] = [:]
    private var pagination = Pagination(pageSize: 25)
    private(set) var plan = StagePlan.empty
    private let featuredTracker = FeaturedSpeakerTracker()
    private let speakingTracker = SpeakingTracker()
    private(set) var speaking = Set<String>()
    var pinned: String? { didSet { replan() } }
    var layout: StageLayout = .speaker { didSet { replan() } }
    var selfViewHidden = false { didSet { replan() } }
    private(set) var incomingVideoPaused = false
    /// Tiles paused by "Turn off incoming video" rather than from their own menu.
    private var pausedByIncomingOff = Set<Int>()

    // Local state
    private(set) var isMuted = false
    /// Joined without microphone permission: audio output only, always muted.
    private(set) var listenOnly = false
    var hasMicrophone: Bool { audioDevicesOption.microphone && !listenOnly }
    private(set) var isLocalVideoOn = false
    private(set) var cameraSendAvailable = true
    private(set) var isPlaybackMuted = false
    private(set) var handRaised = false
    private(set) var connection: ConnectionQuality = .good
    private(set) var startedAt: Date?
    private var everStarted = false
    private var leaveRequested = false
    private var endedByMe = false
    private var poorSince: Date?
    private var weakPromptShown = false
    private var stopped = false
    private(set) var hasEnded = false
    var selectedAudioDevice: MediaDevice?
    var isAppInBackground = false {
        didSet { applyBackgroundState() }
    }
    /// The remote video shown in picture in picture: the one video kept in the background.
    var pictureInPictureAttendee: String? {
        didSet {
            if isAppInBackground && pictureInPictureAttendee != oldValue { updateSubscriptions(force: backgroundVideo) }
        }
    }
    private var backgroundVideo: [String] { pictureInPictureAttendee.map { [$0] } ?? [] }
    /// Video-call picture in picture exists on this device (set by the meeting screen).
    var pictureInPictureAvailable = false
    /// The picture-in-picture window is up or coming up.
    var pictureInPictureActive = false {
        didSet { if !pictureInPictureActive { stopVideoUnlessInPictureInPicture() } }
    }
    /// Your video kept running into the background for picture in picture.
    private var videoKeptInBackground = false
    private var wasVideoOnBeforeBackground = false

    // Chat, captions, metrics
    private(set) var chat: [ChatEntry] = []
    private(set) var unreadChat = 0
    var chatPanelOpen = false { didSet { if chatPanelOpen { unreadChat = 0 } } }
    private let deduper = ChatDeduper()
    private(set) var transcript: [TranscriptEntry] = []
    private var transcriptIndex: [String: Int] = [:]
    private(set) var transcriptionActive = false
    private(set) var captionsStarting = false
    var captionsVisible = false
    private(set) var metricHistory = MetricHistory()

    // Replica / promotion
    let primaryExternalMeetingId: String
    private(set) var isPromoted = false
    private var primaryCredentials: MeetingSessionCredentials?

    private var tickTimer: Timer?
    private var lastSecond = -1
    private var configToken: UUID?

    init(meetingTitle: String, selfName: String, config: DemoConfig, api: DemoApi, joinResponse: JoinMeetingResponse) {
        self.meetingTitle = meetingTitle
        self.selfName = selfName
        self.config = config
        self.api = api
        self.joinResponse = joinResponse
        configuration = JoinRequestService.sessionConfiguration(from: joinResponse)
        audioVideoConfig = JoinRequestService.audioVideoConfiguration(values: config.snapshot, configuration: configuration)
        callKitOption = JoinRequestService.callKitOption(config.string(.callKit))
        logger = ConsoleLogger(name: "MeetingModel", level: JoinRequestService.logLevel(config.string(.logLevel)))
        // Log uploads follow the developer "Server URL" override too.
        postLogger = PostLogger(name: "SDKEvents", configuration: configuration, url: api.logUrl?.absoluteString ?? "")
        primaryExternalMeetingId = joinResponse.joinInfo.primaryExternalMeetingId ?? ""
        super.init()
        if callKitOption == .incoming {
            call = createCall(isOutgoing: false)
        } else if callKitOption == .outgoing {
            call = createCall(isOutgoing: true)
        }
        configToken = config.addListener { [weak self] key in self?.configChanged(key) }
        videoModel.mirrorSelfView = config.bool(.mirrorSelfView)
        restoreCamera()
        applyBackground()
    }

    /// The camera chosen last time (device page, Settings or meeting), for every way into the meeting.
    private func restoreCamera() {
        if let remembered = config.remembered(VideoModel.rememberedCameraKey),
           let device = videoModel.cameras.first(where: { $0.type.description == remembered }) {
            videoModel.selectCamera(device)
        }
    }

    deinit {
        if let token = configToken { config.removeListener(token) }
    }

    private func configChanged(_ key: OptionKey) {
        switch key {
        case .backgroundEffect, .backgroundBlurStrength, .backgroundColor, .backgroundImage:
            applyBackground()
        case .mirrorSelfView:
            videoModel.mirrorSelfView = config.bool(.mirrorSelfView)
        case .logLevel:
            logger.setLogLevel(level: JoinRequestService.logLevel(config.string(.logLevel)))
        case .optimizeForVideoClip:
            screenShareModel.optimizeForVideoClip = config.bool(.optimizeForVideoClip)
        default:
            break
        }
    }

    /// Background effect (live option): blur strength, colour rendered into an image, or an image (yours or the beach).
    /// When it cannot run the option goes back to None with a notice.
    private func applyBackground() {
        let effect = config.string(.backgroundEffect)
        if effect != "none" {
            config.remember("lastBackgroundEffect", effect)
        }
        let upload = effect == "image"
            ? MeetingModule.shared().backgroundImages.data(config.string(.backgroundImage)).flatMap { UIImage(data: $0) }
            : nil
        let ok = videoModel.applyBackground(effect: effect, blurStrength: config.string(.backgroundBlurStrength),
                                            colorHex: config.string(.backgroundColor), upload: upload)
        if !ok {
            config.set(.backgroundEffect, text: "none")
            toast(Str.backgroundUnavailable, ms: 6000)
        }
        onEvent?(.localVideo)
    }

    // MARK: Identity

    var localAttendeeId: String { configuration.credentials.attendeeId }
    var mediaRegion: String { joinResponse.joinInfo.meeting.meeting.mediaRegion }
    var chimeMeetingId: String { configuration.meetingId }
    var isReplica: Bool { !primaryExternalMeetingId.isEmpty }
    var replicaDemoted: Bool { isReplica && !isPromoted }
    var videoDisabled: Bool { configuration.meetingFeatures.videoMaxResolution == VideoResolution.videoDisabled }
    var contentDisabled: Bool {
        videoDisabled || configuration.meetingFeatures.contentMaxResolution == VideoResolution.videoDisabled
    }

    func isSelf(_ attendeeId: String) -> Bool {
        let base = DefaultModality(id: attendeeId).base
        return base == localAttendeeId || base == primaryCredentials?.attendeeId
    }

    /// Your content attendee (an in-app share or the broadcast) is in the meeting.
    var ownContentPresent: Bool {
        roster.keys.contains { AttendeeLook.isContent(attendeeId: $0) && isSelf($0) }
    }

    var contentSharesFull: Bool {
        AttendeeLook.contentSharesFull(attendeeIds: Array(roster.keys)) { isSelf($0) }
    }

    func name(of attendeeId: String) -> String {
        if let entry = roster[attendeeId] { return entry.name }
        let base = DefaultModality(id: attendeeId).base
        if let entry = roster[base] { return entry.name }
        return isSelf(attendeeId) ? selfName : ""
    }

    var elapsedSeconds: Int {
        guard let startedAt = startedAt else { return 0 }
        return Int(Date().timeIntervalSince(startedAt))
    }

    /// People panel order: raised hands first, then by name.
    var sortedRoster: [RosterEntry] {
        roster.values.sorted { a, b in
            if a.handRaised != b.handRaised { return a.handRaised }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    /// Present people, not content shares.
    var peopleCount: Int { roster.values.filter { !$0.isContent }.count }
    var raisedHandCount: Int { roster.values.filter { $0.handRaised }.count }

    // MARK: Start / stop

    /// Starts audio and video. `muted` and `cameraOn` come from the device page.
    func start(muted: Bool, cameraOn: Bool) {
        configureAudioSession()
        do {
            addObservers()
            try audioVideo.start(audioVideoConfiguration: startConfiguration())
        } catch {
            logger.error(msg: "Error starting the meeting: \(error.localizedDescription)")
            finish(.failedToJoin(error.localizedDescription))
            return
        }
        afterStart(muted: muted, cameraOn: cameraOn)
    }

    /// The SDK refuses to start with microphone input when record permission is missing, so without
    /// it the meeting is joined listen-only (output only, no permission needed).
    private func startConfiguration() -> AudioVideoConfiguration {
        if joinedAudioDevices == nil { joinedAudioDevices = AudioDevicesOption(config.snapshot) }
        listenOnly = audioDevicesOption.microphone && Permissions.micStatus != .granted
        if listenOnly { logger.info(msg: "[DEMO] No microphone permission: joining listen-only") }
        let devices = listenOnly ? .outputOnly : JoinRequestService.audioDeviceCapabilities(audioDevicesOption)
        return AudioVideoConfiguration(audioMode: audioVideoConfig.audioMode, audioDeviceCapabilities: devices,
                                       callKitEnabled: audioVideoConfig.callKitEnabled,
                                       enableAudioRedundancy: audioVideoConfig.enableAudioRedundancy,
                                       videoMaxResolution: audioVideoConfig.videoMaxResolution,
                                       reconnectTimeoutMs: audioVideoConfig.reconnectTimeoutMs)
    }

    private func afterStart(muted: Bool, cameraOn: Bool) {
        // Join muted: the SDK accepts a local mute as soon as start() has set the audio client up.
        if muted || replicaDemoted || !hasMicrophone {
            setMuted(true)
        }
        if !hasMicrophone && !isMuted {
            isMuted = true
            onEvent?(.mute)
        }
        audioVideo.startRemoteVideo()
        watchCamera()
        if cameraOn && !videoDisabled && !replicaDemoted {
            startLocalVideo()
        }
        screenShareModel.broadcastCaptureModel.isBlocked = contentDisabled
        startTicking()
    }

    /// In the meeting (the device page shows them before) a camera problem turns your video off, with a toast.
    private func watchCamera() {
        videoModel.onProblem = { [weak self] problem in
            guard let self = self, let problem = problem, self.isLocalVideoOn else { return }
            self.stopLocalVideo()
            self.toast(Str.failed(Str.contextCamera, problem.message))
        }
    }

    func configureAudioSession() {
        MeetingModule.shared().configureAudioSession()
    }

    func leave() {
        leaveRequested = true
        if let call = call, !stopped {
            CallKitManager.shared().endCallFromLocal(with: call)
        } else {
            stopSession()
        }
        // If audio never started the SDK may not report a stop; do not leave the screen stuck.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self = self, self.onEnded != nil else { return }
            self.finish(self.endedByMe ? .ended : .left)
        }
    }

    /// `POST end?title` then stop; a failure clears `endedByMe` and toasts.
    func endForEveryone() {
        endedByMe = true
        api.end(meetingTitle) { [weak self] error in
            guard let self = self else { return }
            if let error = error {
                self.endedByMe = false
                self.toast(Str.failed(Str.contextEnd, error.message))
                return
            }
            self.leave()
        }
    }

    /// Stops at once, without CallKit's end-call request: CallKit ended the call, or the app is being terminated.
    func stopNow() {
        leaveRequested = true
        if everStarted {
            stopSession()
        } else {
            // Declined, unanswered or ended before audio started: no stop callback will come.
            finish(.left)
        }
    }

    private func stopSession() {
        guard !stopped else { return }
        stopped = true
        videoModel.teardown()
        screenShareModel.stopLocalSharing()
        for (_, tile) in remoteTiles {
            audioVideo.unbindVideoView(tileId: tile.tileId)
        }
        if let tile = localTile {
            audioVideo.unbindVideoView(tileId: tile.tileId)
        }
        audioVideo.stopRemoteVideo()
        audioVideo.stop()
    }

    private func finish(_ reason: LeaveReason) {
        hasEnded = true
        tickTimer?.invalidate()
        tickTimer = nil
        if let token = configToken {
            config.removeListener(token)
            configToken = nil
        }
        removeObservers()
        stopSession()
        ToastCenter.shared.clearAll()
        onEnded?(reason)
        onEnded = nil
    }

    // MARK: Mute

    func toggleMute() {
        // A demoted replica attendee stays muted (the dock disables Mute; keyboard shortcuts come here).
        guard !replicaDemoted else { return }
        if !audioDevicesOption.microphone {
            toast(Str.joinedWithoutAudioInput(audioDevicesOption.label), ms: 8000,
                  actions: [ToastCenter.Action(title: Str.openDemoSettings) { [weak self] in
                      guard let self = self else { return }
                      MeetingModule.shared().presentSettings(from: MeetingModule.shared().root, tab: .audio, meeting: self)
                  }])
            return
        }
        if listenOnly {
            toast(Str.listenOnly, ms: 6000, actions: [ToastCenter.Action(title: Str.openSettings) { Permissions.openAppSettings() }])
            return
        }
        setMuted(!isMuted)
    }

    func setMuted(_ muted: Bool) {
        if let call = call, everStarted {
            CallKitManager.shared().setMuted(for: call, isMuted: muted)
            return
        }
        applyMute(muted)
    }

    private func applyMute(_ muted: Bool) {
        if !hasMicrophone && !muted {
            // No microphone: keep the system call UI muted too.
            if let call = call { CallKitManager.shared().setMuted(for: call, isMuted: true) }
            return
        }
        let accepted = muted ? audioVideo.realtimeLocalMute() : audioVideo.realtimeLocalUnmute()
        logger.info(msg: "[DEMO] muted = \(muted), accepted = \(accepted)")
        if accepted {
            isMuted = muted
            onEvent?(.mute)
        }
    }

    // MARK: Camera

    func toggleCamera() {
        if isLocalVideoOn {
            stopLocalVideo()
        } else {
            if !cameraSendAvailable {
                toast(Str.videoAtCapacity)
                return
            }
            startLocalVideo()
        }
    }

    func startLocalVideo() {
        guard !videoDisabled, !replicaDemoted else { return }
        isLocalVideoOn = true
        onEvent?(.localVideo)
        let start = { [weak self] in
            guard let self = self, self.isLocalVideoOn, !self.stopped else { return }
            self.videoModel.startSending(self.audioVideo)
        }
        if videoModel.isCameraRunning {
            start()
        } else {
            videoModel.startCamera { [weak self] ok in
                if ok {
                    start()
                } else if let self = self, self.isLocalVideoOn {
                    // `watchCamera` has already reported the problem when the meeting runs.
                    self.isLocalVideoOn = false
                    self.onEvent?(.localVideo)
                    self.toast(Str.failed(Str.contextCamera, Str.accessOff(Str.camera)))
                }
            }
        }
    }

    func stopLocalVideo() {
        isLocalVideoOn = false
        videoModel.stopSending()
        videoModel.stopCamera()
        onEvent?(.localVideo)
        replan()
    }

    func switchCamera() {
        videoModel.switchCamera()
        onEvent?(.stage)
    }

    private var pictureInPictureCheck: DispatchWorkItem?
    private var contentShareJoinCheck: DispatchWorkItem?

    /// In the background your video stops, unless picture in picture shows it and the camera may keep
    /// running there; it comes back on return.
    private func applyBackgroundState() {
        if isAppInBackground {
            if isLocalVideoOn && pictureInPictureAvailable && videoModel.keepsRunningInPictureInPicture {
                videoKeptInBackground = true
                wasVideoOnBeforeBackground = false
                // The window can come up just after this; without it the camera cannot run here.
                let check = DispatchWorkItem { [weak self] in self?.stopVideoUnlessInPictureInPicture() }
                pictureInPictureCheck = check
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: check)
            } else {
                wasVideoOnBeforeBackground = isLocalVideoOn
                if isLocalVideoOn {
                    videoModel.stopSending()
                    videoModel.stopCamera()
                }
            }
            updateSubscriptions(force: backgroundVideo)
        } else {
            pictureInPictureCheck?.cancel()
            pictureInPictureCheck = nil
            videoKeptInBackground = false
            if wasVideoOnBeforeBackground && isLocalVideoOn {
                videoModel.startCamera { [weak self] ok in
                    guard let self = self, ok else { return }
                    self.videoModel.startSending(self.audioVideo)
                }
            }
            replan()
        }
    }

    /// Picture in picture closed (or never came up) while in the background: stop your video as usual.
    private func stopVideoUnlessInPictureInPicture() {
        guard isAppInBackground, videoKeptInBackground, !pictureInPictureActive else { return }
        videoKeptInBackground = false
        if isLocalVideoOn {
            wasVideoOnBeforeBackground = true
            videoModel.stopSending()
            videoModel.stopCamera()
        }
    }

    // MARK: Audio devices

    var audioDevices: [MediaDevice] { audioVideo.listAudioDevices() }
    var activeAudioDevice: MediaDevice? { audioVideo.getActiveAudioDevice() }
    var microphoneRow: MicrophoneRow {
        MicrophoneRow(devices: audioDevicesOption, allowed: Permissions.micStatus == .granted && !listenOnly,
                      input: AVAudioSession.sharedInstance().currentRoute.inputs.first?.portName ?? activeAudioDevice?.label)
    }

    func chooseAudioDevice(_ device: MediaDevice) {
        selectedAudioDevice = device
        audioVideo.chooseAudioDevice(mediaDevice: device)
    }

    func togglePlaybackMute() {
        if isPlaybackMuted {
            if audioVideo.realtimePlaybackUnmute() { isPlaybackMuted = false }
        } else {
            if audioVideo.realtimePlaybackMute() { isPlaybackMuted = true }
        }
    }

    /// Voice Focus only works once audio has started; before that the option is just remembered.
    func applyNoiseSuppression() {
        guard everStarted else { return }
        let wanted = config.bool(.noiseSuppression)
        if audioVideo.realtimeIsVoiceFocusEnabled() == wanted { return }
        if !audioVideo.realtimeSetVoiceFocusEnabled(enabled: wanted), wanted {
            config.set(.noiseSuppression, bool: false)
            toast(Str.noiseSuppressionUnsupported, ms: 6000)
        }
    }

    // MARK: Stage

    func replan() {
        let localVideo = isLocalVideoOn && localTile != nil
        var videoAttendees = Set(remoteTiles.keys)
        if localVideo { videoAttendees.insert(localAttendeeId) }
        let facts = StageFacts(present: joinOrder.filter { !AttendeeLook.isContent(attendeeId: $0) },
                               localAttendeeId: localAttendeeId,
                               videoAttendees: videoAttendees,
                               localVideoOn: localVideo,
                               selfViewHidden: selfViewHidden,
                               videoOnly: config.bool(.videoOnlyStage),
                               pinned: pinned,
                               layout: layout,
                               featuredSpeaker: featuredTracker.featured,
                               remoteVideoSources: Set(remoteSources.keys))
        let newPlan = StagePolicy.plan(facts, pagination: &pagination)
        plan = newPlan
        if !isAppInBackground {
            updateSubscriptions(force: nil)
        }
        onEvent?(.stage)
    }

    func nextPage() {
        pagination.nextPage()
        replan()
    }

    func previousPage() {
        pagination.previousPage()
        replan()
    }

    /// Subscribes to the current page's remote video only (`TileVideoChoices`), and to content even when
    /// incoming camera video is turned off.
    private func updateSubscriptions(force: [String]?) {
        var wanted: [String: TileSubscription] = [:]
        for id in force ?? plan.subscribedVideo {
            wanted[id] = tileSubscription(id)
        }
        var added: [RemoteVideoSource: VideoSubscriptionConfiguration] = [:]
        var removed: [RemoteVideoSource] = []
        for (id, subscription) in wanted where subscribed[id] != subscription {
            guard let source = remoteSources[id] else { continue }
            let configuration = VideoSubscriptionConfiguration()
            configuration.priority = VideoPriority(rawValue: subscription.priority.rawValue) ?? .high
            switch subscription.resolution {
            case .low: configuration.targetResolution = .low
            case .medium: configuration.targetResolution = .medium
            case .high: configuration.targetResolution = .high
            }
            added[source] = configuration
        }
        for id in subscribed.keys where wanted[id] == nil {
            if let source = remoteSources[id] { removed.append(source) }
        }
        subscribed = wanted.filter { remoteSources[$0.key] != nil }
        if !added.isEmpty || !removed.isEmpty {
            audioVideo.updateVideoSourceSubscriptions(addedOrUpdated: added, removed: removed)
        }
    }

    func tile(for attendeeId: String) -> VideoTileState? {
        attendeeId == localAttendeeId ? localTile : remoteTiles[attendeeId]
    }

    func bind(_ view: VideoRenderView, tileId: Int) {
        audioVideo.bindVideoView(videoView: view, tileId: tileId)
    }

    func unbind(tileId: Int) {
        audioVideo.unbindVideoView(tileId: tileId)
    }

    /// The resolution and priority the tile menu shows checked.
    func tileSubscription(_ attendeeId: String) -> TileSubscription {
        tileChoices.subscription(attendeeId, featured: plan.featured, pinned: pinned)
    }

    func chooseTileVideo(_ attendeeId: String, resolution: TileVideoResolution) {
        tileChoices.choose(resolution, for: attendeeId)
        replan()
    }

    func chooseTileVideo(_ attendeeId: String, priority: TileVideoPriority) {
        tileChoices.choose(priority, for: attendeeId)
        replan()
    }

    func togglePin(_ attendeeId: String) {
        pinned = pinned == attendeeId ? nil : attendeeId
    }

    func isPaused(_ attendeeId: String) -> Bool {
        guard let tile = remoteTiles[attendeeId] else { return false }
        return pausedByUser.contains(tile.tileId)
    }

    func togglePause(_ attendeeId: String) {
        guard let tile = remoteTiles[attendeeId] else { return }
        if pausedByUser.contains(tile.tileId) {
            pausedByUser.remove(tile.tileId)
            pausedByIncomingOff.remove(tile.tileId)
            audioVideo.resumeRemoteVideoTile(tileId: tile.tileId)
        } else {
            pausedByUser.insert(tile.tileId)
            audioVideo.pauseRemoteVideoTile(tileId: tile.tileId)
        }
        onEvent?(.stage)
    }

    /// "Turn off incoming video": pauses every remote camera tile (content keeps playing), new ones too.
    func turnOffIncomingVideo() {
        incomingVideoPaused = true
        for (id, tile) in remoteTiles where !AttendeeLook.isContent(attendeeId: id) && !pausedByUser.contains(tile.tileId) {
            pausedByUser.insert(tile.tileId)
            pausedByIncomingOff.insert(tile.tileId)
            audioVideo.pauseRemoteVideoTile(tileId: tile.tileId)
        }
        toast(Str.incomingVideoOff, ms: 3000)
        onEvent?(.stage)
    }

    /// Resumes the tiles "Turn off incoming video" paused; tiles paused from their own menu stay paused.
    func turnOnIncomingVideo() {
        incomingVideoPaused = false
        for tileId in pausedByIncomingOff {
            pausedByUser.remove(tileId)
            audioVideo.resumeRemoteVideoTile(tileId: tileId)
        }
        pausedByIncomingOff.removeAll()
        onEvent?(.stage)
    }

    // MARK: Chat

    func sendChat(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !replicaDemoted else { return }
        do {
            try audioVideo.realtimeSendDataMessage(topic: DemoTopics.chat, data: trimmed, lifetimeMs: DemoTopics.chatLifetimeMs)
        } catch {
            toast(Str.failed(Str.contextSend, error.localizedDescription))
            return
        }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        deduper.recordOwn(trimmed, nowMs: now)
        chat.append(ChatEntry(senderId: localAttendeeId, senderName: Str.you, text: trimmed, timestampMs: now, isSelf: true))
        onEvent?(.chat)
    }

    // MARK: Reactions and hands

    func sendReaction(_ emoji: String) {
        guard !replicaDemoted else { return }
        send(.emoji(emoji))
        showReaction(attendeeId: localAttendeeId, emoji: emoji, sender: Str.you)
    }

    func toggleHand() {
        guard !replicaDemoted else { return }
        handRaised.toggle()
        send(.hand(raised: handRaised))
        setHand(localAttendeeId, raised: handRaised)
        if let promoted = primaryCredentials?.attendeeId {
            setHand(promoted, raised: handRaised)
        }
    }

    private func send(_ message: ReactionMessage) {
        do {
            try audioVideo.realtimeSendDataMessage(topic: DemoTopics.reaction, data: message.json,
                                                   lifetimeMs: DemoTopics.reactionLifetimeMs)
        } catch {
            logger.error(msg: "[DEMO] Failed sending reaction: \(error.localizedDescription)")
        }
    }

    private func setHand(_ attendeeId: String, raised: Bool) {
        guard var entry = roster[attendeeId] else { return }
        entry.handRaised = raised
        roster[attendeeId] = entry
        onEvent?(.hands)
        onEvent?(.roster)
    }

    private func showReaction(attendeeId: String, emoji: String, sender: String) {
        reactions[attendeeId] = emoji
        reactionClearWork[attendeeId]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.reactions.removeValue(forKey: attendeeId)
            self?.onEvent?(.stage)
        }
        reactionClearWork[attendeeId] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
        onEvent?(.reaction(attendeeId: attendeeId, emoji: emoji, sender: sender))
        onEvent?(.stage)
    }

    // MARK: Captions

    /// "Show captions": starts transcription for the meeting when it is not running.
    func startCaptions(openSettings: @escaping () -> Void) {
        captionsVisible = true
        guard !transcriptionActive, !captionsStarting else {
            onEvent?(.transcription)
            return
        }
        let request: TranscriptionRequest
        do {
            request = try TranscriptionRequest.build(config.snapshot)
        } catch {
            captionsVisible = false
            toast(Str.couldNotStartTranscription(Str.languageOptionsNeedTwo), actions: [
                ToastCenter.Action(title: Str.captionsSettings, handler: openSettings),
            ])
            onEvent?(.transcription)
            return
        }
        captionsStarting = true
        onEvent?(.transcription)
        api.startTranscription(meetingTitle, request) { [weak self] error in
            guard let self = self else { return }
            self.captionsStarting = false
            if let error = error {
                self.captionsVisible = false
                self.toast(Str.couldNotStartTranscription(error.message), actions: [
                    ToastCenter.Action(title: Str.captionsSettings, handler: openSettings),
                ])
            } else {
                self.toast(Str.startingTranscription, ms: 3000)
            }
            self.onEvent?(.transcription)
        }
    }

    func hideCaptions() {
        captionsVisible = false
        onEvent?(.transcription)
    }

    func stopTranscription() {
        api.stopTranscription(meetingTitle) { [weak self] error in
            if let error = error {
                self?.toast(Str.couldNotStopTranscription(error.message))
            }
        }
    }

    // MARK: Promotion (replica meetings)

    func togglePromotion() {
        if isPromoted {
            audioVideo.demoteFromPrimaryMeeting()
            return
        }
        if let credentials = primaryCredentials {
            audioVideo.promoteToPrimaryMeeting(credentials: credentials, observer: self)
            return
        }
        let request = JoinRequest(meeting: primaryExternalMeetingId, name: "promoted-\(selfName)", region: mediaRegion)
        api.join(request) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case let .success(response):
                let credentials = JoinRequestService.sessionConfiguration(from: response).credentials
                self.primaryCredentials = credentials
                self.logger.info(msg: "[DEMO] Promoting to the primary meeting")
                self.audioVideo.promoteToPrimaryMeeting(credentials: credentials, observer: self)
            case let .failure(error):
                self.toast(Str.promotionFailed(error.message), actions: [
                    ToastCenter.Action(title: Str.retry) { [weak self] in self?.togglePromotion() },
                ])
            }
        }
    }

    private func applyPromotionState() {
        if replicaDemoted {
            if !isMuted { applyMute(true) }
            if isLocalVideoOn { stopLocalVideo() }
            screenShareModel.stopLocalSharing()
        }
        onEvent?(.promotion)
    }

    // MARK: Helpers

    func toast(_ message: String, ms: Int = 8000, actions: [ToastCenter.Action] = []) {
        logger.info(msg: "[DEMO] Toast: \(message)")
        ToastCenter.shared.show(message, durationMs: ms, actions: actions)
    }

    private func startTicking() {
        tickTimer?.invalidate()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func tick() {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let newSpeaking = speakingTracker.speaking(nowMs: now)
        if newSpeaking != speaking {
            speaking = newSpeaking
            onEvent?(.levels)
        }
        if featuredTracker.tick(nowMs: now) {
            replan()
        }
        if let since = poorSince, !weakPromptShown, !incomingVideoPaused, Date().timeIntervalSince(since) >= 15 {
            weakPromptShown = true
            toast(Str.weakConnectionStill, ms: 15000, actions: [
                ToastCenter.Action(title: Str.turnOffIncomingVideo) { [weak self] in self?.turnOffIncomingVideo() },
            ])
        }
        let second = elapsedSeconds
        if second != lastSecond {
            lastSecond = second
            onEvent?(.timer)
            if screenShareModel.broadcastCaptureModel.isActive {
                screenShareModel.broadcastCaptureModel.reportOwnContent(present: ownContentPresent)
            }
        }
    }

    private func addObservers() {
        audioVideo.addAudioVideoObserver(observer: self)
        audioVideo.addRealtimeObserver(observer: self)
        audioVideo.addVideoTileObserver(observer: self)
        audioVideo.addMetricsObserver(observer: self)
        audioVideo.addDeviceChangeObserver(observer: self)
        audioVideo.addActiveSpeakerObserver(policy: DefaultActiveSpeakerPolicy(), observer: self)
        audioVideo.addRealtimeDataMessageObserver(topic: DemoTopics.chat, observer: self)
        audioVideo.addRealtimeDataMessageObserver(topic: DemoTopics.reaction, observer: self)
        audioVideo.addEventAnalyticsObserver(observer: self)
        audioVideo.addRealtimeTranscriptEventObserver?(observer: self)
        audioVideo.addContentShareObserver(observer: self)
        screenShareModel.inAppCaptureModel.stoppedHandler = { [weak self] stop in
            if let message = stop.message { self?.toast(message) }
        }
        screenShareModel.onChange = { [weak self] in self?.onEvent?(.share) }
        screenShareModel.optimizeForVideoClip = config.bool(.optimizeForVideoClip)
    }

    private var observersRemoved = false

    private func removeObservers() {
        guard !observersRemoved else { return }
        observersRemoved = true
        audioVideo.removeAudioVideoObserver(observer: self)
        audioVideo.removeRealtimeObserver(observer: self)
        audioVideo.removeVideoTileObserver(observer: self)
        audioVideo.removeMetricsObserver(observer: self)
        audioVideo.removeDeviceChangeObserver(observer: self)
        audioVideo.removeActiveSpeakerObserver(observer: self)
        audioVideo.removeRealtimeDataMessageObserverFromTopic(topic: DemoTopics.chat)
        audioVideo.removeRealtimeDataMessageObserverFromTopic(topic: DemoTopics.reaction)
        audioVideo.removeEventAnalyticsObserver(observer: self)
        audioVideo.removeRealtimeTranscriptEventObserver?(observer: self)
        audioVideo.removeContentShareObserver(observer: self)
        screenShareModel.inAppCaptureModel.detach()
    }

    // MARK: CallKit

    private var callKitMuted = false
    private var callKitCameraOn = false

    /// CallKit joins skip the device page; the remembered mute and camera choices apply.
    func prepareCallKitStart(muted: Bool, cameraOn: Bool) {
        callKitMuted = muted
        callKitCameraOn = cameraOn
    }

    private func createCall(isOutgoing: Bool) -> Call {
        let call = Call(uuid: uuid, handle: meetingTitle, isOutgoing: isOutgoing)
        call.hasVideo = !videoDisabled
        call.isReadytoConfigureHandler = { [weak self] in
            self?.configureAudioSession()
        }
        call.isAudioSessionActiveHandler = { [weak self] in
            guard let self = self, !self.stopped else { return }
            let resumingFromHold = self.everStarted
            do {
                if !resumingFromHold { self.addObservers() }
                try self.audioVideo.start(audioVideoConfiguration: self.startConfiguration())
            } catch {
                self.logger.error(msg: "Error starting the meeting: \(error.localizedDescription)")
                self.finish(.failedToJoin(error.localizedDescription))
                return
            }
            if resumingFromHold {
                self.audioVideo.startRemoteVideo()
                // stop() on hold dropped the local video source; the camera kept running.
                if self.isLocalVideoOn { self.videoModel.startSending(self.audioVideo) }
                if self.isMuted { _ = self.audioVideo.realtimeLocalMute() }
                self.replan()
            } else {
                self.afterStart(muted: self.callKitMuted, cameraOn: self.callKitCameraOn)
            }
        }
        call.isEndedHandler = { [weak self] in self?.stopNow() }
        call.isRefusedHandler = { [weak self] error in
            guard let self = self, !self.everStarted else { return }
            self.finish(.failedToJoin(Str.callKitRefused(error.localizedDescription)))
        }
        call.isMutedHandler = { [weak self] muted in
            guard let self = self else { return }
            if self.replicaDemoted && !muted, let call = self.call {
                // Unmuted from the system call screen: a demoted replica attendee stays muted.
                CallKitManager.shared().setMuted(for: call, isMuted: true)
                return
            }
            self.applyMute(muted)
        }
        call.isOnHoldHandler = { [weak self] onHold in
            guard let self = self else { return }
            if onHold {
                // stop() drops the video client and its subscriptions; resume sends them all again.
                self.subscribed.removeAll()
                self.audioVideo.stop()
            }
            self.onEvent?(.connection)
        }
        return call
    }

    var isOnHold: Bool { call?.isOnHold ?? false }

    func resumeCallKitMeeting() {
        if let call = call {
            CallKitManager.shared().setHeld(with: call, isOnHold: false)
        }
    }
}

// MARK: AudioVideoObserver

extension MeetingModel: AudioVideoObserver {
    func audioSessionDidStartConnecting(reconnecting: Bool) {
        logger.info(msg: "[DEMO] audioSessionDidStartConnecting reconnecting=\(reconnecting)")
        if reconnecting {
            connection = .reconnecting
            toast(Str.reconnecting, ms: 4000)
            onEvent?(.connection)
        } else {
            call?.isConnectingHandler?()
        }
    }

    func audioSessionDidStart(reconnecting: Bool) {
        logger.info(msg: "[DEMO] audioSessionDidStart reconnecting=\(reconnecting)")
        connection = .good
        poorSince = nil
        if !everStarted {
            everStarted = true
            startedAt = Date()
            call?.isConnectedHandler?()
            onEvent?(.started)
            if handRaised { send(.hand(raised: true)) }
        }
        applyNoiseSuppression()
        // A route chosen before start() would be overridden by Bluetooth, so choose it again now.
        if let device = selectedAudioDevice {
            audioVideo.chooseAudioDevice(mediaDevice: device)
        }
        onEvent?(.connection)
    }

    func audioSessionDidDrop() {
        logger.info(msg: "[DEMO] audioSessionDidDrop")
    }

    func audioSessionDidStopWithStatus(sessionStatus: MeetingSessionStatus) {
        let code = sessionStatus.statusCode
        logger.info(msg: "[DEMO] audioSessionDidStopWithStatus \(code.description)")
        if let call = call {
            switch code {
            case .ok:
                if call.isOnHold { return }
            case .audioCallEnded, .audioServerHungup:
                CallKitManager.shared().reportCallEndedFromRemote(with: call, reason: .remoteEnded)
            case .audioJoinedFromAnotherDevice:
                CallKitManager.shared().reportCallEndedFromRemote(with: call, reason: .answeredElsewhere)
            case .audioDisconnectAudio:
                CallKitManager.shared().reportCallEndedFromRemote(with: call, reason: .declinedElsewhere)
            default:
                CallKitManager.shared().reportCallEndedFromRemote(with: call, reason: .failed)
            }
        }
        let reason: LeaveReason
        if endedByMe || code == .audioCallEnded {
            reason = .ended
        } else if code == .audioServerHungup {
            reason = .removed
        } else if code == .ok {
            reason = .left
        } else if !everStarted {
            reason = .failedToJoin(code.description)
        } else {
            reason = .disconnected
        }
        finish(reason)
    }

    func audioSessionDidCancelReconnect() {
        logger.info(msg: "[DEMO] audioSessionDidCancelReconnect")
    }

    func connectionDidRecover() {
        connection = .good
        poorSince = nil
        onEvent?(.connection)
    }

    func connectionDidBecomePoor() {
        connection = .poor
        poorSince = Date()
        toast(Str.weakConnection, ms: 5000)
        onEvent?(.connection)
    }

    func videoSessionDidStartConnecting() {
        logger.info(msg: "[DEMO] videoSessionDidStartConnecting")
    }

    func videoSessionDidStartWithStatus(sessionStatus: MeetingSessionStatus) {
        logger.info(msg: "[DEMO] videoSessionDidStartWithStatus \(sessionStatus.statusCode.description)")
        if sessionStatus.statusCode == .videoAtCapacityViewOnly {
            toast(Str.cannotStartCamera)
            if isLocalVideoOn { stopLocalVideo() }
        }
    }

    func videoSessionDidStopWithStatus(sessionStatus: MeetingSessionStatus) {
        logger.info(msg: "[DEMO] videoSessionDidStopWithStatus \(sessionStatus.statusCode.description)")
    }

    func remoteVideoSourcesDidBecomeAvailable(sources: [RemoteVideoSource]) {
        for source in sources {
            remoteSources[source.attendeeId] = source
        }
        replan()
    }

    func remoteVideoSourcesDidBecomeUnavailable(sources: [RemoteVideoSource]) {
        for source in sources {
            remoteSources.removeValue(forKey: source.attendeeId)
            subscribed.removeValue(forKey: source.attendeeId)
        }
        audioVideo.updateVideoSourceSubscriptions(addedOrUpdated: [:], removed: sources)
        replan()
    }

    func cameraSendAvailabilityDidChange(available: Bool) {
        let changed = available != cameraSendAvailable
        cameraSendAvailable = available
        if changed && !isLocalVideoOn && everStarted {
            toast(available ? Str.cameraAvailable : Str.cameraAtCapacity, ms: 5000)
        }
    }
}

// MARK: RealtimeObserver

extension MeetingModel: RealtimeObserver {
    func attendeesDidJoin(attendeeInfo: [AttendeeInfo]) {
        var someoneNew = false
        for info in attendeeInfo where roster[info.attendeeId] == nil {
            let id = info.attendeeId
            roster[id] = RosterEntry(attendeeId: id, name: AttendeeLook.displayName(externalUserId: info.externalUserId))
            joinOrder.append(id)
            logger.info(msg: "[DEMO] attendee joined \(id)")
            if AttendeeLook.isContent(attendeeId: id) {
                // Someone else's share replaces yours unless several are allowed.
                if !isSelf(id), screenShareModel.inAppCaptureModel.isSharing, !config.bool(.maxContentShare) {
                    screenShareModel.stopLocalSharing()
                    screenShareModel.broadcastCaptureModel.isBlocked = contentDisabled
                    toast(Str.shareReplaced(name(of: DefaultModality(id: id).base)))
                }
                screenShareModel.broadcastCaptureModel.reportOwnContent(present: ownContentPresent)
                onEvent?(.share)
            } else if !isSelf(id) {
                someoneNew = true
                announce(Str.attendeeJoined(roster[id]?.name ?? ""))
            }
        }
        if someoneNew && handRaised {
            send(.hand(raised: true))
        }
        onEvent?(.roster)
        replan()
    }

    func attendeesDidLeave(attendeeInfo: [AttendeeInfo]) {
        removeAttendees(attendeeInfo)
    }

    func attendeesDidDrop(attendeeInfo: [AttendeeInfo]) {
        removeAttendees(attendeeInfo)
    }

    private func removeAttendees(_ attendeeInfo: [AttendeeInfo]) {
        for info in attendeeInfo {
            let id = info.attendeeId
            guard let entry = roster.removeValue(forKey: id) else { continue }
            joinOrder.removeAll { $0 == id }
            speakingTracker.remove(id)
            if pinned == id { pinned = nil }
            if !entry.isContent && !isSelf(id) {
                announce(Str.attendeeLeft(entry.name))
            }
            if entry.isContent {
                screenShareModel.broadcastCaptureModel.reportOwnContent(present: ownContentPresent)
                onEvent?(.share)
            }
        }
        onEvent?(.roster)
        onEvent?(.hands)
        replan()
    }

    /// Joined / left toasts only 5 s after you joined and while at most 10 people are here.
    private func announce(_ message: String) {
        guard let startedAt = startedAt, Date().timeIntervalSince(startedAt) > 5, peopleCount <= 10 else { return }
        toast(message, ms: 3000)
    }

    func attendeesDidMute(attendeeInfo: [AttendeeInfo]) {
        updateMuted(attendeeInfo, muted: true)
    }

    func attendeesDidUnmute(attendeeInfo: [AttendeeInfo]) {
        updateMuted(attendeeInfo, muted: false)
    }

    private func updateMuted(_ attendeeInfo: [AttendeeInfo], muted: Bool) {
        for info in attendeeInfo {
            roster[info.attendeeId]?.muted = muted
            if info.attendeeId == localAttendeeId, isMuted != muted {
                isMuted = muted
                onEvent?(.mute)
            }
        }
        onEvent?(.levels)
    }

    func volumeDidChange(volumeUpdates: [VolumeUpdate]) {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        for update in volumeUpdates {
            let id = update.attendeeInfo.attendeeId
            let level = MeetingClock.levelFraction(volumeRawValue: update.volumeLevel.rawValue)
            roster[id]?.level = level
            roster[id]?.muted = update.volumeLevel == .muted
            if !AttendeeLook.isContent(attendeeId: id) {
                speakingTracker.update(attendeeId: id, level: level, nowMs: now)
            }
        }
        speaking = speakingTracker.speaking(nowMs: now)
        onEvent?(.levels)
    }

    func signalStrengthDidChange(signalUpdates: [SignalUpdate]) {
        for update in signalUpdates {
            roster[update.attendeeInfo.attendeeId]?.signal = update.signalStrength
        }
        onEvent?(.levels)
    }
}

// MARK: ActiveSpeakerObserver

extension MeetingModel: ActiveSpeakerObserver {
    var observerId: String { activeSpeakerObserverId }

    func activeSpeakerDidDetect(attendeeInfo: [AttendeeInfo]) {
        let loudest = attendeeInfo.first { roster[$0.attendeeId] != nil && !isSelf($0.attendeeId) }?.attendeeId
        if featuredTracker.update(loudest: loudest, nowMs: Int64(Date().timeIntervalSince1970 * 1000)) {
            replan()
        }
    }
}

// MARK: VideoTileObserver

extension MeetingModel: VideoTileObserver {
    func videoTileDidAdd(tileState: VideoTileState) {
        logger.info(msg: "[DEMO] videoTileDidAdd \(tileState.tileId) \(tileState.attendeeId) local=\(tileState.isLocalTile)")
        if tileState.isLocalTile && !tileState.isContent {
            localTile = tileState
            onEvent?(.localVideo)
        } else {
            remoteTiles[tileState.attendeeId] = tileState
            if incomingVideoPaused && !tileState.isContent {
                pausedByUser.insert(tileState.tileId)
                pausedByIncomingOff.insert(tileState.tileId)
                audioVideo.pauseRemoteVideoTile(tileId: tileState.tileId)
            }
        }
        replan()
    }

    func videoTileDidRemove(tileState: VideoTileState) {
        logger.info(msg: "[DEMO] videoTileDidRemove \(tileState.tileId) \(tileState.attendeeId)")
        audioVideo.unbindVideoView(tileId: tileState.tileId)
        pausedByUser.remove(tileState.tileId)
        pausedByIncomingOff.remove(tileState.tileId)
        pausedByPolicy.remove(tileState.tileId)
        if tileState.isLocalTile && !tileState.isContent {
            localTile = nil
        } else if remoteTiles[tileState.attendeeId]?.tileId == tileState.tileId {
            remoteTiles.removeValue(forKey: tileState.attendeeId)
        }
        replan()
    }

    func videoTileDidPause(tileState: VideoTileState) {
        if tileState.pauseState == .pausedForPoorConnection {
            pausedByPolicy.insert(tileState.tileId)
        }
        onEvent?(.stage)
    }

    func videoTileDidResume(tileState: VideoTileState) {
        pausedByPolicy.remove(tileState.tileId)
        onEvent?(.stage)
    }

    func videoTileSizeDidChange(tileState: VideoTileState) {
        logger.info(msg: "[DEMO] videoTileSizeDidChange \(tileState.tileId) \(tileState.videoStreamContentWidth)x\(tileState.videoStreamContentHeight)")
        onEvent?(.stage)
    }
}

// MARK: DataMessageObserver

extension MeetingModel: DataMessageObserver {
    func dataMessageDidReceived(dataMessage: DataMessage) {
        switch dataMessage.topic {
        case DemoTopics.chat:
            receiveChat(dataMessage)
        case DemoTopics.reaction:
            receiveReaction(dataMessage)
        default:
            break
        }
    }

    private func receiveChat(_ message: DataMessage) {
        if message.throttled {
            logger.info(msg: "[DEMO] Message is throttled. Please resend")
            return
        }
        guard let text = message.text() else { return }
        let isSelfMessage = isSelf(message.senderAttendeeId)
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        guard deduper.accept(senderAttendeeId: message.senderAttendeeId, timestampMs: message.timestampMs, text: text,
                             isSelf: isSelfMessage, nowMs: now) else {
            return
        }
        chat.append(ChatEntry(senderId: message.senderAttendeeId,
                              senderName: isSelfMessage ? Str.you : AttendeeLook.displayName(externalUserId: message.senderExternalUserId),
                              text: text, timestampMs: message.timestampMs, isSelf: isSelfMessage))
        if !isSelfMessage && !chatPanelOpen {
            unreadChat += 1
        }
        onEvent?(.chat)
    }

    private func receiveReaction(_ message: DataMessage) {
        guard !isSelf(message.senderAttendeeId), let reaction = ReactionMessage.decode(message.data) else { return }
        let sender = AttendeeLook.displayName(externalUserId: message.senderExternalUserId)
        switch reaction {
        case let .hand(raised):
            let wasRaised = roster[message.senderAttendeeId]?.handRaised ?? false
            setHand(message.senderAttendeeId, raised: raised)
            if raised && !wasRaised {
                toast(Str.raisedHand(sender), ms: 5000)
            }
        case let .emoji(value):
            showReaction(attendeeId: message.senderAttendeeId, emoji: value, sender: sender)
        }
    }
}

// MARK: MetricsObserver

extension MeetingModel: MetricsObserver {
    func metricsDidReceive(metrics: [AnyHashable: Any]) {
        guard let observable = metrics as? [ObservableMetric: Any] else {
            logger.error(msg: "The received metrics \(metrics) is not of type [ObservableMetric: Any].")
            return
        }
        let pairs = observable.map { ("\($0.key.description)", "\($0.value)") }.sorted { $0.0 < $1.0 }
        logger.debug(debugFunction: { "Media metrics received: {" + pairs.map { "\($0.0)=\($0.1)" }.joined(separator: ", ") + "}" })
        var sample: [String: Double] = [:]
        for (metric, value) in observable {
            sample[metric.description] = MetricHistory.number(value)
        }
        metricHistory.append(sample)
        onEvent?(.metrics)
    }
}

/// The last 60 samples of every media metric, one per metrics callback (about one a second), nil
/// where a callback did not carry the metric. It keeps filling while the metrics panel is closed.
struct MetricHistory {
    static let capacity = 60
    private var rings: [String: [Double?]] = [:]
    private var everSeen: Set<String> = []
    /// Samples per metric so far, at most `capacity`.
    private(set) var length = 0

    mutating func append(_ sample: [String: Double]) {
        length = min(MetricHistory.capacity, length + 1)
        for name in Set(rings.keys).union(sample.keys) {
            var ring = rings[name] ?? Array(repeating: nil, count: length - 1)
            ring.append(sample[name])
            if ring.count > length {
                ring.removeFirst(ring.count - length)
            }
            rings[name] = ring
        }
        everSeen.formUnion(sample.keys)
    }

    func samples(_ name: String) -> [Double?] {
        rings[name] ?? Array(repeating: nil, count: length)
    }

    /// The metric had a value at least once in this meeting.
    func hasData(_ name: String) -> Bool { everSeen.contains(name) }

    static func number(_ value: Any) -> Double? {
        let number: Double?
        if let double = value as? Double {
            number = double
        } else if let int = value as? Int {
            number = Double(int)
        } else {
            number = Double("\(value)")
        }
        return number.flatMap { $0.isFinite ? $0 : nil }
    }
}

// MARK: DeviceChangeObserver

extension MeetingModel: DeviceChangeObserver {
    func audioDeviceDidChange(freshAudioDeviceList: [MediaDevice]) {
        logger.info(msg: "[DEMO] Audio devices: " + freshAudioDeviceList.map { "\($0.label) (\($0.type))" }.joined(separator: ", "))
        if let selected = selectedAudioDevice, !freshAudioDeviceList.contains(where: { $0.label == selected.label }) {
            selectedAudioDevice = nil
            toast(Str.microphoneDisconnected(activeAudioDevice?.label), ms: 6000)
        }
    }
}

// MARK: ContentShareObserver

extension MeetingModel: ContentShareObserver {
    func contentShareDidStart() {
        logger.info(msg: "[DEMO] contentShareDidStart")
        contentShareJoinCheck?.cancel()
        let check = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.screenShareModel.inAppCaptureModel.refuseIfNotLetIn(ownContentPresent: self.ownContentPresent)
        }
        contentShareJoinCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + ContentShareLimit.joinTimeout, execute: check)
        onEvent?(.share)
    }

    func contentShareDidStop(status: ContentShareStatus) {
        logger.info(msg: "[DEMO] contentShareDidStop \(status.statusCode.description)")
        contentShareJoinCheck?.cancel()
        contentShareJoinCheck = nil
        onEvent?(.share)
    }
}

// MARK: PrimaryMeetingPromotionObserver

extension MeetingModel: PrimaryMeetingPromotionObserver {
    func didPromoteToPrimaryMeeting(status: MeetingSessionStatus) {
        DispatchQueue.main.async {
            self.logger.info(msg: "[DEMO] Promotion finished with \(status.statusCode.description)")
            if status.statusCode == .ok {
                self.isPromoted = true
                self.toast(Str.promoted, ms: 4000)
            } else {
                self.isPromoted = false
                self.toast(Str.promotionFailed(status.statusCode.description), actions: [
                    ToastCenter.Action(title: Str.retry) { [weak self] in self?.togglePromotion() },
                ])
            }
            self.applyPromotionState()
        }
    }

    func didDemoteFromPrimaryMeeting(status: MeetingSessionStatus) {
        DispatchQueue.main.async {
            self.logger.info(msg: "[DEMO] Demoted with \(status.statusCode.description)")
            self.isPromoted = false
            self.toast(Str.demoted(status.statusCode.description), actions: [
                ToastCenter.Action(title: Str.retryPromotion) { [weak self] in self?.togglePromotion() },
            ])
            self.applyPromotionState()
        }
    }
}

// MARK: TranscriptEventObserver

extension MeetingModel: TranscriptEventObserver {
    func transcriptEventDidReceive(transcriptEvent: TranscriptEvent) {
        if let status = transcriptEvent as? TranscriptionStatus {
            let time = DateFormatter.localizedString(from: Date(timeIntervalSince1970: Double(status.eventTimeMs) / 1000),
                                                     dateStyle: .none, timeStyle: .medium)
            let type = status.type.description.lowercased()
            let line = config.bool(.developerMode)
                ? Str.transcriptionStatus(type: type, time: time, region: status.transcriptionRegion,
                                          configuration: status.transcriptionConfiguration, reason: status.message)
                : Str.transcriptionStatusBrief(type: type, time: time, language: nil, reason: status.message)
            transcript.append(.status(line))
            switch status.type {
            case .started, .resumed:
                transcriptionActive = true
                captionsVisible = true
            case .stopped, .failed:
                if transcriptionActive { toast(Str.transcriptionStopped, ms: 4000) }
                transcriptionActive = false
                captionsVisible = false
            default:
                break
            }
            onEvent?(.transcription)
        } else if let event = transcriptEvent as? Transcript {
            if !transcriptionActive {
                transcriptionActive = true
                captionsVisible = true
                onEvent?(.transcription)
            }
            for result in event.results {
                guard let alternative = result.alternatives.first else { continue }
                let attendee = alternative.items.first?.attendee
                let attendeeId = attendee?.attendeeId ?? ""
                let speaker = attendee.map { AttendeeLook.displayName(externalUserId: $0.externalUserId) } ?? ""
                let lowConfidence = alternative.items.filter { ($0.confidence ?? 1) < 0.3 }.map { $0.content }
                let entities = alternative.entities?.flatMap { $0.content.components(separatedBy: " ") } ?? []
                let line = TranscriptLine(key: result.resultId, attendeeId: attendeeId, speaker: speaker,
                                          text: alternative.transcript, lowConfidenceWords: lowConfidence,
                                          entityWords: entities, isPartial: result.isPartial,
                                          language: result.languageCode)
                if let index = transcriptIndex[result.resultId] {
                    transcript[index] = .line(line)
                } else {
                    transcript.append(.line(line))
                    transcriptIndex[result.resultId] = transcript.count - 1
                }
            }
        }
        onEvent?(.transcript)
    }

    /// The captions bar's last three lines.
    var recentCaptions: [TranscriptLine] {
        var lines: [TranscriptLine] = []
        for entry in transcript.reversed() {
            if case let .line(line) = entry {
                lines.insert(line, at: 0)
                if lines.count == 3 { break }
            }
        }
        return lines
    }
}

// MARK: EventAnalyticsObserver

extension MeetingModel: EventAnalyticsObserver {
    func eventDidReceive(name: EventName, attributes: [AnyHashable: Any]) {
        let merged = attributes.merging(audioVideo.getCommonEventAttributes()) { _, new in new }
        var stringKeyed = [String: Any]()
        merged.forEach { key, value in stringKeyed[String(describing: key)] = String(describing: value) }
        if let data = try? JSONSerialization.data(withJSONObject: ["name": "\(name)", "attributes": stringKeyed], options: []),
           let message = String(data: data, encoding: .utf8) {
            postLogger.info(msg: message)
        }
        switch name {
        case .meetingStartSucceeded:
            logger.info(msg: "Meeting started on: \(audioVideo.getCommonEventAttributes().toJsonString())")
        case .meetingEnded, .meetingFailed:
            logger.info(msg: "\(audioVideo.getMeetingHistory())")
            postLogger.publishLog()
        default:
            break
        }
    }
}
