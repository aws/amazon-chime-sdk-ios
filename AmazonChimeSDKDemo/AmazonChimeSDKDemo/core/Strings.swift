//
//  Strings.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import Foundation

/// Every user-facing string. The copy is shared with the other demo apps, so a change here belongs
/// there too.
enum Str {
    // MARK: Join
    static let joinTitle = "Join a meeting"
    static let meetingField = "Meeting title or ID"
    static let meetingPlaceholder = "my-meeting"
    static let nameField = "Your name"
    static let namePlaceholder = "Ada"
    static let mediaRegion = "Media region"
    static let continueButton = "Continue"
    static let startMeeting = "Start meeting"
    static let settings = "Settings"
    static let connecting = "Connecting"
    static func meetingExists(_ region: String) -> String { "Meeting in progress · \(region)" }
    static let meetingNew = "New meeting. It will be created in the region below."
    static let meetingNotRunning = "This meeting isn't running yet."
    static func versionTag(_ version: String) -> String { "amazon-chime-sdk-ios@\(version)" }

    // MARK: Permission cards
    static let allowTitle = "Allow microphone and camera"
    static let allowBody = "The call needs your microphone and camera. When iOS asks, choose Allow."
    static let blockedTitle = "Microphone and camera are blocked"
    static let blockedBody = "The call needs your microphone and camera. Open Settings, allow them for this app, then come back."
    static let continueWithout = "Continue without them"
    static let openSettings = "Open Settings"

    // MARK: Failed / left
    static let couldNotJoin = "Could not join the meeting"
    static let unableToJoin = "Unable to join meeting"
    static let unableToJoinBody = "There was an issue joining that meeting. Check your connectivity and try again."
    static let backToJoin = "Back to join"
    static func meetingLabel(_ meeting: String) -> String { "Meeting: \(meeting)" }
    static func errorLabel(_ message: String) -> String { "Error: \(message)" }
    static func serverError(_ message: String) -> String { "Server error: \(message)" }
    static let invalidServerUrl = "Invalid server URL"
    static func httpStatus(_ code: Int) -> String { "HTTP \(code)" }
    static let unexpectedServerResponse = "Unexpected server response"
    static let leftMeeting = "You left the meeting"
    static let meetingHasEnded = "The meeting has ended"
    static let removedFromMeeting = "You were removed from the meeting"
    static let disconnectedFromMeeting = "You were disconnected"
    static let backToStart = "Back to start"
    static let rejoin = "Rejoin"
    static let demoServerUnreachable = "Couldn't reach the demo server. Try again."

    // MARK: Device check
    static let back = "Back"
    static let joinNow = "Join now"
    static let joining = "Joining"
    /// `{meeting}` and `{name}` are shown in bold.
    static let joiningMeetingAs = "Joining {meeting} as {name}."
    static let cameraIsOff = "Camera is off"
    static let cameraUnavailable = "Camera unavailable"
    static let joinWithMicOn = "Join with microphone on"
    static let joinWithMicMuted = "Join with microphone muted"
    static let joinWithCameraOn = "Join with camera on"
    static let joinWithCameraOff = "Join with camera off"
    static let microphoneBlockedLabel = "Microphone unavailable"
    static let listenOnly = "Microphone access is off for this app, so you are in the meeting listen-only."
    static func joinedWithoutAudioInput(_ audioDevices: String) -> String {
        "You joined with Audio devices set to \(audioDevices), so there is no microphone. Change it in Settings, then rejoin."
    }
    static let microphoneNotUsed = "No microphone in this meeting"
    static func notUsedByAudioDevices(_ audioDevices: String) -> String { "Not used (Audio devices: \(audioDevices))" }
    static func backgroundToggle(_ effect: String) -> String { "Background effect: \(effect)" }
    static let microphone = "Microphone"
    static let speaker = "Speaker"
    static let camera = "Camera"
    static let backgroundEffect = "Background effect"
    static let noiseSuppression = "Suppress background noise"
    static let noiseSuppressionDescription = "Amazon Voice Focus"
    static let inputLevel = "Input level"
    static let testMicrophone = "Test microphone"
    static let testMicrophoneDescription = "Records 3 seconds and plays them back"
    static let microphoneRouteNote = "Uses the audio route chosen under Speaker."
    static func micTestRecording(_ seconds: Int) -> String { "Recording, plays back in \(seconds) s" }
    static let playing = "Playing"
    static func micTestFailed(_ message: String) -> String { "Microphone test failed: \(message)" }
    static let micTestRecordingFailed = "Recording failed."
    static let playTestSound = "Play test sound"
    static let playTestSoundDescription = "A short tone on this speaker"
    static let deviceSelectionUnavailable = "Device selection unavailable"
    static let resolution = "Resolution"
    static func resolutionValue(_ width: Int, _ height: Int) -> String { "\(width) × \(height)" }
    static let frontCamera = "Front camera"
    static let backCamera = "Back camera"
    // Device problem lines
    static func accessOff(_ kind: String) -> String { "\(kind) access is off for this app." }
    static let cameraInUse = "Your camera is in use by another app. Close it, then try again."
    static let cameraNotFound = "No camera found."
    static let cameraFailed = "Your camera could not start."
    /// Spoken values of on / off controls.
    static let stateOn = "on"
    static let stateOff = "off"
    /// The name shown for an attendee whose name is not known yet.
    static let unknownName = "?"

    // MARK: Connection check
    static let connectionChecking = "Checking your connection…"
    static let connectionReady = "Your connection is ready"
    static let connectionTcpOnly = "UDP is blocked, so audio and video will go over TCP, which can add delay."
    static let connectionBlockedAll = "Neither UDP nor TCP reaches the media servers. Allow UDP 3478 or TCP 443 to *.chime.aws."
    static func connectionNoSignaling(_ reason: String) -> String { "Could not reach the meeting: \(reason)." }
    static let reasonSignalingFailed = "signaling connection failed"
    static let reasonNoTurn = "no TURN credentials"
    static let reasonNoReply = "no reply from signaling"

    // MARK: Dock
    static let mute = "Mute"
    static let unmute = "Unmute"
    static let startVideo = "Start video"
    static let stopVideo = "Stop video"
    static func withBackgroundEffect(_ label: String) -> String { "\(label), background effect on" }
    static let share = "Share"
    static let stopShare = "Stop share"
    static let shareScreen = "Share screen"
    static let stopSharing = "Stop sharing"
    static func peopleCount(_ count: Int) -> String { count == 1 ? "1 person" : "\(count) people" }
    static func unreadCount(_ count: Int) -> String { "\(count) unread" }

    // MARK: Keyboard shortcuts (iPad)
    static let keyMute = "Mute or unmute"
    static let keyVideo = "Start or stop video"
    static let keyPeople = "Show or hide people"
    static let keyChat = "Show or hide chat"
    static let keyLeave = "Leave the meeting"
    static let keyClosePanel = "Close the panel"
    static let people = "People"
    static let chat = "Chat"
    static let more = "More"
    static let leave = "Leave"
    static let transcript = "Transcript"
    static let audioOptions = "Audio options"
    static let cameraOptions = "Camera options"
    static let videoConfiguration = "Video configuration"
    static let videoMaxBitrate = "Local video max bitrate (kbps)"
    static let videoMaxBitrateDefault = "SDK default"
    static func videoMaxBitrateValue(_ kbps: UInt32) -> String { "Up to \(kbps) kbps" }
    static let apply = "Apply"
    static let videoMaxBitrateInvalid = "Enter the bitrate as a whole number of kbps."
    static let endMeetingForEveryone = "End meeting for everyone"
    static let promote = "Promote to the primary meeting"
    static let demote = "Demote from the primary meeting"

    // MARK: Header / details
    static let meetingDetails = "Meeting details"
    static let title = "Title"
    static let meetingId = "Meeting ID"
    static let yourAttendeeId = "Your attendee ID"
    static let joinLink = "Join link"
    static let copyJoinLink = "Copy join link"
    static let copyLink = "Copy link"
    static let copyJoinLinkWithOptions = "Copy join link with these options"
    static let joinLinkCopied = "Join link copied."
    static let weakConnectionShort = "Weak connection"
    static let reconnecting = "Reconnecting"
    static func regionWithCode(_ name: String, _ code: String) -> String { "\(name) · \(code)" }
    static let shareJoinLink = "Share join link"
    static let close = "Close"
    static let done = "Done"
    static let cancel = "Cancel"
    static let dismiss = "Dismiss"

    // MARK: Leave dialog
    static let leaveTitle = "Leave the meeting?"
    static let leaveBody = "You can rejoin with the same link."
    static let endTitle = "End the meeting for everyone?"
    static let endBody = "Everyone is disconnected and the meeting cannot be joined again."
    static let endForEveryone = "End for everyone"

    // MARK: Stage
    static let noOneHasCamera = "No one else has their camera on."
    static let onlyOneHere = "You're the only one here."
    static let youSuffix = " (you)"
    static let contentSuffix = " (content)"
    static func cameraOffTile(_ name: String) -> String { "\(name), camera off" }
    static let paused = "Paused"
    static let pausedLowBandwidth = "Paused: low bandwidth"
    static let previousPage = "Previous page of videos"
    static let nextPage = "Next page of videos"
    static let videoTileOptions = "Video tile options"
    static let mirrorMyVideo = "Mirror my video"
    static let stopMirroring = "Stop mirroring my video"
    static let pinToStage = "Pin to stage"
    static let pinned = "Pinned"
    static let unpin = "Unpin"
    static let pauseVideo = "Pause video"
    static let resumeVideo = "Resume video"
    static let videoResolution = "Video resolution"
    static let videoResolutionNote = "Choose the display resolution for the selected video."
    static let videoPriority = "Video priority"
    static let videoPriorityNote = "Choose the display priority order for the selected video."
    static let lowest = "Lowest"
    static let low = "Low"
    static let medium = "Medium"
    static let high = "High"
    static let highest = "Highest"
    static let hideSelfView = "Hide self view"
    static let showSelfView = "Show self view"
    static let callOnHold = "The call is on hold."
    static let resume = "Resume"

    // MARK: More menu
    static let meetingSection = "Meeting"
    static let layout = "Layout"
    static let viewSection = "View"
    static let layoutSpeaker = "Speaker"
    static let layoutSpeakerDescription = "Whoever is talking, large"
    static let layoutGallery = "Gallery"
    static let layoutGalleryDescription = "Everyone the same size"
    static let layoutSpotlight = "Spotlight"
    static let layoutSpotlightDescription = "Only the speaker or shared content"
    static let showMediaMetrics = "Show media metrics"
    static let hideMediaMetrics = "Hide media metrics"
    static let developerOptions = "Show developer options"
    static let showCaptions = "Show captions"
    static let startLiveCaptions = "Start live captions"
    static let startLiveCaptionsDescription = "Starts live transcription for everyone in the meeting"
    static let stopTranscriptionForEveryone = "Stop transcription for everyone"
    static let videoOnlyStage = "Show only people with video"
    static let openDemoSettings = "Open settings"
    static let muteIncomingAudio = "Mute incoming audio"
    static let applyBackgroundEffects = "Apply background effects"

    // MARK: Share menu (iOS: in-app capture and the ReplayKit broadcast extension)
    static let shareThisApp = "Share this app"
    static let shareThisAppDescription = "Only what this app shows"
    static let optimizeForVideoClip = "Optimize for video clip"
    static let takesEffectNextShare = "Takes effect when sharing next starts"
    static let shareDeviceScreen = "Share your screen"
    static let shareDeviceScreenDescription = "The system asks to start a broadcast"
    static let shareUnavailableSimulator = "Not available in the simulator"
    static let screenShareUnavailable = "Screen sharing isn't available on this device."

    // MARK: iOS-only notices
    static let leaveToOpenLink = "Leave the meeting to open a meeting link."
    static let callKitIncomingSoon = "CallKit: the incoming call arrives in 10 s."
    static let callKitUnavailable = "CallKit is not available"
    static func callKitRefused(_ reason: String) -> String { "CallKit did not start the call: \(reason)" }

    // MARK: Reactions
    static let raiseHand = "Raise hand"
    static let lowerHand = "Lower hand"
    static let handRaised = "Hand raised"
    static func raisedHand(_ name: String) -> String { "\(name) raised their hand" }
    static func handsRaised(_ count: Int) -> String { "\(count) raised \(count == 1 ? "hand" : "hands")" }
    static let you = "You"

    // MARK: Panels
    static let closePeople = "Close people"
    static let closeChat = "Close chat"
    static let closeTranscript = "Close transcript"
    static let transcriptEmpty = "Captions will appear here."
    static let closeMediaMetrics = "Close media metrics"
    static let mediaMetrics = "Media metrics"
    static let messageEveryone = "Message everyone"
    static let send = "Send"
    static let newMessages = "New messages"
    static let chatEmpty = "Messages go to everyone in the meeting and are gone when it ends."
    static let replicaCannotSend = "Promote to the primary meeting to send messages"
    static let connectionLost = "Connection lost"
    static let muted = "Muted"
    static let speaking = "Speaking"
    static let microphoneOn = "Microphone on"

    // MARK: Media metrics
    static let metricsNetwork = "Network"
    static let metricsAudio = "Audio"
    static let metricsVideo = "Video"
    static let chartBandwidth = "Available bandwidth"
    static let chartRoundTrip = "Round trip"
    static let chartPacketLoss = "Packet loss"
    static let chartJitter = "Jitter"
    static let chartBitrate = "Bitrate"
    static let chartFrameRate = "Frame rate"
    static let chartContentShareBitrate = "Content share bitrate"
    static let seriesSend = "Send"
    static let seriesReceive = "Receive"
    static let seriesSent = "Sent"
    static let seriesReceived = "Received"
    static let seriesVideo = "Video"
    static let seriesAudio = "Audio"
    static let unitKbps = "kbps"
    static let unitMs = "ms"
    static let unitPercent = "%"
    static let unitFps = "fps"
    static let noValue = "–"
    static func chartTitle(_ title: String, unit: String) -> String { "\(title) (\(unit))" }
    static func chartMax(_ value: String) -> String { "\(value) max" }
    static func chartSummary(_ title: String, unit: String, values: [String]) -> String {
        "\(title), \(unit): " + values.joined(separator: ", ")
    }

    // MARK: Transcription
    static let startingTranscription = "Starting live transcription"
    static let transcriptionStopped = "Live transcription stopped."
    static func couldNotStartTranscription(_ message: String) -> String { "Could not start transcription: \(message)" }
    static func couldNotStopTranscription(_ message: String) -> String { "Could not stop transcription: \(message)" }
    static let captionsSettings = "Captions settings"
    static let languageOptionsNeedTwo = "Language identification needs at least two language options."
    static func transcriptionStatus(type: String, time: String, region: String, configuration: String, reason: String?) -> String {
        "Live transcription \(type) at \(time) in \(region) with configuration \(configuration)"
            + (reason.map { " due to \"\($0)\"." } ?? "")
    }
    static func transcriptionStatusBrief(type: String, time: String, language: String?, reason: String?) -> String {
        "Live transcription \(type) at \(time)" + (language.map { " (\($0))" } ?? "") + (reason.map { ": \($0)" } ?? ".")
    }

    // MARK: Toasts
    static func failed(_ context: String, _ message: String) -> String { "Failed \(context): \(message)" }
    static func attendeeJoined(_ name: String) -> String { "\(name) joined." }
    static func attendeeLeft(_ name: String) -> String { "\(name) left." }
    static let weakConnection = "Your connection is weak. Video quality may drop."
    static let weakConnectionStill = "Your connection is still weak. Turning off incoming video can help the audio."
    static let turnOffIncomingVideo = "Turn off incoming video"
    static let turnOnIncomingVideo = "Turn on incoming video"
    static let incomingVideoOff = "Incoming video is off."
    static let cameraAvailable = "You can turn on your camera now."
    static let cameraAtCapacity = "Camera video is unavailable: the meeting is at capacity."
    static let cannotStartCamera = "Cannot turn on camera: the meeting is at its video capacity."
    static let videoAtCapacity = "Video cannot be started: the meeting is at its video capacity."
    static func microphoneDisconnected(_ label: String?) -> String {
        "Microphone disconnected. Now using \(label ?? "the default microphone")."
    }
    static func shareReplaced(_ name: String) -> String { "\(name) started sharing, so your share stopped." }
    static let contentShareRefused = "Sharing could not start: the meeting already has as many content shares as it allows."
    static let contentShareFailed = "Sharing stopped: the content share connection failed."
    static let settingsReset = "Settings are back to their defaults."
    static let undo = "Undo"
    static let promoted = "Promoted to the primary meeting."
    static func promotionFailed(_ status: String) -> String { "Failed to promote to primary meeting: \(status)" }
    static func demoted(_ status: String) -> String { "Demoted from the primary meeting: \(status)" }
    static let retry = "Retry"
    static let retryPromotion = "Retry promotion"
    static let noiseSuppressionUnsupported = "Noise suppression is not supported on this device."
    static let backgroundUnavailable = "Background effects could not start on this device, so the camera shows as is."

    // Contexts for `failed(_:_:)`.
    static let contextCamera = "changing the camera"
    static let contextEnd = "ending the meeting"
    static let contextRejoin = "rejoining"
    static let contextSend = "sending the message"

    // MARK: Settings
    static let settingsTitle = "Settings"
    static let reset = "Reset"
    static let resetTitle = "Reset to defaults"
    static let devicesSection = "Devices"
    static let optionsSection = "Options"
    static let cameraSection = "Camera"
    static let backgroundSection = "Background"
    static let imagesSection = "Images"
    static let colorsSection = "Colors"
    static let contentShareSection = "Content share"
    static let beach = "Beach"
    static func yourImage(_ position: Int) -> String { "Your image \(position)" }
    static func deleteYourImage(_ position: Int) -> String { "Delete your image \(position)" }
    static let uploadImage = "Upload image"
    static let imageUnreadable = "That file could not be read as an image."
    static let imageNotSaved = "This image could not be saved, so it is used until you leave."
    static let effectNone = "None"
    static let effectBlur = "Blur"
    static let effectColor = "Color"
    static let effectImage = "Image"
    static let colorNames = ["Blue", "Teal", "Green", "Purple", "Red", "Slate", "Stone"]
    static let joinInfoOverride = "Override join info"
    static let joinInfoOverrideHelp = "Join a meeting created outside the demo server: paste {\"JoinInfo\": {\"Meeting\": <GetMeeting response>, \"Attendee\": <CreateAttendee response>}}. Continue then skips the demo server. Clear it to join normally."
    static func invalidJoinInfoOverride(_ detail: String) -> String { "Invalid join info override: \(detail)" }
    static let joinInfoNotJson = "it is not a JSON object."
    static func joinInfoMissing(_ path: String) -> String { "\(path) is missing." }
    static func joinInfoWrongType(_ path: String) -> String { "\(path) has the wrong type." }
    static func joinInfoOverrideReady(_ meeting: String, _ name: String) -> String { "Continue joins \(meeting) as \(name)." }
    static let joinInfoOverrideActive = "Override join info is set in Settings, so Continue joins that meeting."
}
