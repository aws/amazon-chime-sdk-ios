//
//  DemoOptions.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import Foundation

// One option table drives the Settings screen, deep links, share links and persistence. The URL
// params are shared with the other demo apps' meeting links, so keep them unchanged.

enum OptionKey: String, CaseIterable {
    case theme, logLevel, serverUrl, joinInfoOverride, callKit
    case joinMuted, noiseSuppression, echoReduction, audioMode, audioDevices, disableAudioRedundancy, reconnectTimeoutMs
    case cameraOnAtJoin, mirrorSelfView, videoOnlyStage
    case backgroundEffect, backgroundBlurStrength, backgroundColor, backgroundImage
    case maxContentShare, optimizeForVideoClip
    case captionsSize, captionsLanguage
    case transcriptionEngine, transcriptionRegion, transcriptionIdentifyLanguage
    case transcriptionLanguageOptions, transcriptionPreferredLanguage, transcriptionCustomLanguageModel
    case transcriptionPartialStabilization, transcriptionStability
    case transcriptionPiiIdentification, transcriptionPiiRedaction, transcriptionPiiEntityTypes
    case videoMaxResolution, contentMaxResolution, maxAttendeeCount
    case replicaMeeting, primaryMeetingId
    case audioCapability, videoCapability, contentCapability
    case developerMode
}

enum OptionAudience { case user, developer }

/// When a change takes effect: immediately, at the next join, or only when the join creates the meeting.
enum OptionApplies { case live, join, create }

enum OptionGroup: String, CaseIterable {
    case general, audio, video, captions, meeting, replica, attendee

    var label: String {
        switch self {
        case .general: return "General"
        case .audio: return "Audio"
        case .video: return "Video"
        case .captions: return "Captions"
        case .meeting: return "Meeting creation"
        case .replica: return "Replica meeting"
        case .attendee: return "Attendee creation"
        }
    }
}

struct OptionChoice: Equatable {
    let value: String
    let label: String
}

enum OptionKind {
    case boolean
    case select([OptionChoice], segmented: Bool)
    case text(placeholder: String, pattern: String?)
    case multilineText
    case number(min: Int, max: Int, placeholder: String)
}

enum OptionValue: Equatable {
    case bool(Bool)
    case text(String)
    case number(Int?)

    var boolValue: Bool {
        if case let .bool(value) = self { return value }
        return false
    }

    var stringValue: String {
        switch self {
        case let .text(value): return value
        case let .bool(value): return value ? "1" : "0"
        case let .number(value): return value.map { String($0) } ?? ""
        }
    }

    var numberValue: Int? {
        if case let .number(value) = self { return value }
        return nil
    }
}

/// Read-only view of every option value, handed to `showIf`.
struct OptionValues {
    var raw: [OptionKey: OptionValue]

    func bool(_ key: OptionKey) -> Bool { raw[key]?.boolValue ?? false }
    func string(_ key: OptionKey) -> String { raw[key]?.stringValue ?? "" }
    func number(_ key: OptionKey) -> Int? { raw[key]?.numberValue }
}

struct OptionSpec {
    let key: OptionKey
    /// URL / deep-link parameter; nil = not linkable.
    let param: String?
    let label: String
    let help: String?
    let group: OptionGroup
    let section: String?
    let audience: OptionAudience
    let applies: OptionApplies
    let persist: Bool
    /// No Settings row (set from another control).
    let hidden: Bool
    let kind: OptionKind
    let defaultValue: OptionValue
    let showIf: ((OptionValues) -> Bool)?

    init(_ key: OptionKey, param: String?, label: String, help: String? = nil, group: OptionGroup,
         section: String? = nil, audience: OptionAudience, applies: OptionApplies, persist: Bool = false,
         hidden: Bool = false, kind: OptionKind, defaultValue: OptionValue, showIf: ((OptionValues) -> Bool)? = nil) {
        self.key = key
        self.param = param
        self.label = label
        self.help = help
        self.group = group
        self.section = section
        self.audience = audience
        self.applies = applies
        self.persist = persist
        self.hidden = hidden
        self.kind = kind
        self.defaultValue = defaultValue
        self.showIf = showIf
    }

    var choices: [OptionChoice] {
        if case let .select(choices, _) = kind { return choices }
        return []
    }

    func label(forValue value: String) -> String {
        choices.first { $0.value == value }?.label ?? value
    }

    /// URL form: booleans as 1/0.
    func serialize(_ value: OptionValue) -> String {
        value.stringValue
    }

    /// Parses a URL or stored string; nil when it does not validate (unknown choice, out of range, ...).
    func parse(_ string: String) -> OptionValue? {
        switch kind {
        case .boolean:
            switch string.lowercased() {
            case "1", "true", "": return .bool(true)
            case "0", "false": return .bool(false)
            default: return nil
            }
        case let .select(choices, _):
            return choices.contains { $0.value == string } ? .text(string) : nil
        case let .text(_, pattern):
            if let pattern = pattern, string.range(of: pattern, options: [.regularExpression, .caseInsensitive]) == nil {
                return nil
            }
            return .text(string)
        case .multilineText:
            return .text(string)
        case let .number(min, max, _):
            if string.isEmpty { return .number(nil) }
            guard let number = Int(string), number >= min, number <= max else { return nil }
            return .number(number)
        }
    }
}

enum DemoRegions {
    /// The join card's region list, in display order.
    static let all: [OptionChoice] = [
        OptionChoice(value: "us-east-1", label: "United States (N. Virginia)"),
        OptionChoice(value: "ap-northeast-1", label: "Japan (Tokyo)"),
        OptionChoice(value: "ap-southeast-1", label: "Singapore"),
        OptionChoice(value: "af-south-1", label: "South Africa (Cape Town)"),
        OptionChoice(value: "eu-south-1", label: "Italy (Milan)"),
        OptionChoice(value: "ap-south-1", label: "India (Mumbai)"),
        OptionChoice(value: "ap-northeast-2", label: "South Korea (Seoul)"),
        OptionChoice(value: "ap-southeast-2", label: "Australia (Sydney)"),
        OptionChoice(value: "ca-central-1", label: "Canada"),
        OptionChoice(value: "eu-central-1", label: "Germany (Frankfurt)"),
        OptionChoice(value: "eu-north-1", label: "Sweden (Stockholm)"),
        OptionChoice(value: "eu-west-1", label: "Ireland"),
        OptionChoice(value: "eu-west-2", label: "United Kingdom (London)"),
        OptionChoice(value: "eu-west-3", label: "France (Paris)"),
        OptionChoice(value: "sa-east-1", label: "Brazil (São Paulo)"),
        OptionChoice(value: "il-central-1", label: "Israel (Tel Aviv)"),
        OptionChoice(value: "us-east-2", label: "United States (Ohio)"),
        OptionChoice(value: "us-west-1", label: "United States (N. California)"),
        OptionChoice(value: "us-west-2", label: "United States (Oregon)"),
        OptionChoice(value: "us-gov-west-1", label: "GovCloud (US-West)"),
        OptionChoice(value: "us-gov-east-1", label: "GovCloud (US-East)"),
    ]

    static let fallback = "us-east-1"

    static func displayName(_ code: String) -> String {
        all.first { $0.value == code }?.label ?? code
    }

    static func isKnown(_ code: String) -> Bool {
        all.contains { $0.value == code }
    }
}

/// The "Audio devices" option: which local audio devices the meeting opens.
enum AudioDevicesOption: String {
    case inputAndOutput = "inputAndOutput"
    case outputOnly = "outputOnly"
    case neither = "none"

    init(_ values: OptionValues) {
        self = AudioDevicesOption(rawValue: values.string(.audioDevices)) ?? .inputAndOutput
    }

    var microphone: Bool { self == .inputAndOutput }
    var speaker: Bool { self != .neither }
    var label: String { DemoOptions.spec(.audioDevices).label(forValue: rawValue) }
}

/// The Microphone row on the device page, in Settings and in Audio options: the current input (iOS picks it
/// with the audio route), or why there is none.
struct MicrophoneRow: Equatable {
    let title: String
    let detail: String?

    init(title: String, detail: String?) {
        self.title = title
        self.detail = detail
    }

    init(devices: AudioDevicesOption, allowed: Bool, input: String?) {
        if !devices.microphone {
            self.init(title: Str.notUsedByAudioDevices(devices.label), detail: nil)
        } else if !allowed {
            self.init(title: Str.microphoneBlockedLabel, detail: Str.accessOff(Str.microphone))
        } else {
            self.init(title: input ?? Str.deviceSelectionUnavailable, detail: Str.microphoneRouteNote)
        }
    }
}

/// The Video configuration dialog's max bitrate field: empty is 0 (the SDK default); nil when it is not a
/// whole number of kbps.
enum VideoMaxBitrate {
    static func parse(_ text: String) -> UInt32? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? 0 : UInt32(trimmed)
    }
}

enum DemoOptions {
    private static let capabilityChoices = [
        OptionChoice(value: "SendReceive", label: "Send and receive"),
        OptionChoice(value: "Send", label: "Send only"),
        OptionChoice(value: "Receive", label: "Receive only"),
        OptionChoice(value: "None", label: "None"),
    ]

    private static func transcribe(_ values: OptionValues) -> Bool {
        values.string(.transcriptionEngine) == "transcribe"
    }

    /// In share-link parameter order.
    static let all: [OptionSpec] = [
        OptionSpec(.theme, param: "theme", label: "Appearance", group: .general, audience: .user, applies: .live,
                   persist: true,
                   kind: .select([OptionChoice(value: "auto", label: "Match system"),
                                  OptionChoice(value: "dark", label: "Dark"),
                                  OptionChoice(value: "light", label: "Light")], segmented: false),
                   defaultValue: .text("auto")),
        OptionSpec(.logLevel, param: "log-level", label: "SDK log level", group: .general, audience: .developer,
                   applies: .live,
                   kind: .select([OptionChoice(value: "debug", label: "Debug"),
                                  OptionChoice(value: "info", label: "Info"),
                                  OptionChoice(value: "warn", label: "Warn"),
                                  OptionChoice(value: "error", label: "Error"),
                                  OptionChoice(value: "off", label: "Off")], segmented: false),
                   defaultValue: .text("debug")),
        OptionSpec(.serverUrl, param: nil, label: "Server URL",
                   help: "Leave empty to use the server this app was built with.", group: .general,
                   audience: .developer, applies: .join, persist: true,
                   kind: .text(placeholder: "https://example.com/Prod/", pattern: nil), defaultValue: .text("")),
        OptionSpec(.joinInfoOverride, param: nil, label: Str.joinInfoOverride, help: Str.joinInfoOverrideHelp, group: .general,
                   audience: .developer, applies: .join,
                   kind: .multilineText, defaultValue: .text("")),
        // iOS: CallKit integration (existing CallKitOption).
        OptionSpec(.callKit, param: "callkit", label: "CallKit", group: .general, audience: .developer,
                   applies: .join,
                   kind: .select([OptionChoice(value: "none", label: "Don't use CallKit"),
                                  OptionChoice(value: "incoming", label: "Incoming call in 10 s"),
                                  OptionChoice(value: "outgoing", label: "Outgoing call")], segmented: false),
                   defaultValue: .text("none")),
        OptionSpec(.joinMuted, param: "join-muted", label: "Join muted", group: .audio, audience: .user,
                   applies: .join, persist: true, hidden: true, kind: .boolean, defaultValue: .bool(false)),
        OptionSpec(.noiseSuppression, param: "voice-focus", label: "Noise suppression (Amazon Voice Focus)",
                   group: .audio, section: Str.optionsSection, audience: .user, applies: .live, persist: true,
                   kind: .boolean, defaultValue: .bool(false)),
        OptionSpec(.echoReduction, param: "echo-reduction", label: "Echo reduction",
                   help: "Removes echo along with noise suppression. Set when the meeting is created.",
                   group: .audio, section: Str.optionsSection, audience: .user, applies: .create,
                   kind: .boolean, defaultValue: .bool(false)),
        OptionSpec(.audioMode, param: "audio-mode", label: "Audio mode", group: .audio, section: Str.optionsSection,
                   audience: .developer, applies: .join,
                   kind: .select([OptionChoice(value: "stereo48k", label: "Stereo 48 kHz"),
                                  OptionChoice(value: "mono48k", label: "Mono 48 kHz"),
                                  OptionChoice(value: "mono16k", label: "Mono 16 kHz")], segmented: false),
                   defaultValue: .text("stereo48k")),
        OptionSpec(.audioDevices, param: "audio-devices", label: "Audio devices", group: .audio, section: Str.optionsSection, audience: .developer, applies: .join,
                   kind: .select([OptionChoice(value: AudioDevicesOption.inputAndOutput.rawValue, label: "Input and output"),
                                  OptionChoice(value: AudioDevicesOption.outputOnly.rawValue, label: "Output only"),
                                  OptionChoice(value: AudioDevicesOption.neither.rawValue, label: "None")], segmented: false),
                   defaultValue: .text(AudioDevicesOption.inputAndOutput.rawValue)),
        OptionSpec(.disableAudioRedundancy, param: "disable-audio-redundancy", label: "Disable audio redundancy (RED)",
                   group: .audio, section: Str.optionsSection, audience: .developer, applies: .join,
                   kind: .boolean, defaultValue: .bool(false)),
        // Empty uses the SDK's default (180000 ms).
        OptionSpec(.reconnectTimeoutMs, param: "reconnect-timeout-ms", label: "Reconnect timeout (ms)",
                   group: .audio, section: Str.optionsSection, audience: .developer, applies: .join,
                   kind: .number(min: 0, max: 600000, placeholder: "180000"), defaultValue: .number(nil)),
        OptionSpec(.cameraOnAtJoin, param: "camera-on", label: "Join with camera on", group: .video, audience: .user,
                   applies: .join, persist: true, hidden: true, kind: .boolean, defaultValue: .bool(true)),
        OptionSpec(.mirrorSelfView, param: "mirror", label: Str.mirrorMyVideo, group: .video, audience: .user,
                   applies: .live, persist: true, hidden: true, kind: .boolean, defaultValue: .bool(true)),
        OptionSpec(.videoOnlyStage, param: "video-only", label: Str.videoOnlyStage,
                   help: "Leave the name tiles of people with their camera off out of the stage.",
                   group: .video, section: Str.optionsSection, audience: .user, applies: .live, persist: true,
                   kind: .boolean, defaultValue: .bool(false)),
        OptionSpec(.backgroundEffect, param: "background", label: "Background", group: .video,
                   section: Str.backgroundSection, audience: .user, applies: .live, persist: true,
                   kind: .select([OptionChoice(value: "none", label: Str.effectNone),
                                  OptionChoice(value: "blur", label: Str.effectBlur),
                                  OptionChoice(value: "color", label: Str.effectColor),
                                  OptionChoice(value: "image", label: Str.effectImage)], segmented: false),
                   defaultValue: .text("none")),
        OptionSpec(.backgroundBlurStrength, param: "background-blur", label: "Blur strength", group: .video,
                   section: Str.backgroundSection, audience: .user, applies: .live, persist: true,
                   kind: .select([OptionChoice(value: "low", label: "Light"),
                                  OptionChoice(value: "medium", label: "Medium"),
                                  OptionChoice(value: "high", label: "Strong")], segmented: true),
                   defaultValue: .text("medium"), showIf: { $0.string(.backgroundEffect) == "blur" }),
        OptionSpec(.backgroundColor, param: "background-color", label: "Background color", group: .video,
                   audience: .user, applies: .live, persist: true, hidden: true,
                   kind: .text(placeholder: "#1d4ed8", pattern: "^#[0-9a-f]{6}$"), defaultValue: .text("#1d4ed8")),
        OptionSpec(.backgroundImage, param: nil, label: "Background image", group: .video,
                   audience: .user, applies: .live, persist: true, hidden: true,
                   kind: .text(placeholder: "", pattern: "^[0-9]+\\.jpg$"), defaultValue: .text("")),
        OptionSpec(.maxContentShare, param: "max-content-share",
                   label: "Allow the maximum number of simultaneous content shares", group: .video,
                   section: Str.contentShareSection, audience: .developer, applies: .live,
                   kind: .boolean, defaultValue: .bool(false)),
        OptionSpec(.optimizeForVideoClip, param: nil, label: Str.optimizeForVideoClip, group: .video, audience: .user,
                   applies: .live, hidden: true, kind: .boolean, defaultValue: .bool(false)),
        OptionSpec(.captionsSize, param: "captions-size", label: "Caption size", group: .captions, audience: .user,
                   applies: .live, persist: true,
                   kind: .select([OptionChoice(value: "small", label: "Small"),
                                  OptionChoice(value: "medium", label: "Medium"),
                                  OptionChoice(value: "large", label: "Large")], segmented: false),
                   defaultValue: .text("medium")),
        OptionSpec(.captionsLanguage, param: "captions-language", label: "Captions language",
                   help: "Used when you start captions. Applies to the next start.", group: .captions,
                   audience: .user, applies: .live, persist: true,
                   kind: .select([OptionChoice(value: "en-US", label: "US English (en-US)"),
                                  OptionChoice(value: "en-GB", label: "British English (en-GB)"),
                                  OptionChoice(value: "en-AU", label: "Australian English (en-AU)"),
                                  OptionChoice(value: "es-US", label: "US Spanish (es-US)"),
                                  OptionChoice(value: "fr-CA", label: "Canadian French (fr-CA)"),
                                  OptionChoice(value: "fr-FR", label: "French (fr-FR)"),
                                  OptionChoice(value: "it-IT", label: "Italian (it-IT)"),
                                  OptionChoice(value: "de-DE", label: "German (de-DE)"),
                                  OptionChoice(value: "pt-BR", label: "Brazilian Portuguese (pt-BR)"),
                                  OptionChoice(value: "ja-JP", label: "Japanese (ja-JP)"),
                                  OptionChoice(value: "ko-KR", label: "Korean (ko-KR)"),
                                  OptionChoice(value: "zh-CN", label: "Mandarin Chinese - Mainland (zh-CN)"),
                                  OptionChoice(value: "hi-IN", label: "Hindi, Indian (hi-IN)"),
                                  OptionChoice(value: "th-TH", label: "Thai (th-TH)")], segmented: false),
                   defaultValue: .text("en-US"),
                   showIf: { transcribe($0) && !$0.bool(.transcriptionIdentifyLanguage) }),
        OptionSpec(.transcriptionEngine, param: "transcription-engine", label: "Transcription engine",
                   group: .captions, audience: .developer, applies: .live,
                   kind: .select([OptionChoice(value: "transcribe", label: "Amazon Transcribe"),
                                  OptionChoice(value: "transcribe_medical", label: "Amazon Transcribe Medical (en-US)")],
                                 segmented: false),
                   defaultValue: .text("transcribe")),
        OptionSpec(.transcriptionRegion, param: "transcription-region", label: "Transcription region",
                   group: .captions, audience: .developer, applies: .live,
                   kind: .select([OptionChoice(value: "auto", label: "Auto"),
                                  OptionChoice(value: "", label: "Not specified"),
                                  OptionChoice(value: "ap-northeast-1", label: "Japan (Tokyo)"),
                                  OptionChoice(value: "ap-northeast-2", label: "South Korea (Seoul)"),
                                  OptionChoice(value: "ap-southeast-2", label: "Australia (Sydney)"),
                                  OptionChoice(value: "ca-central-1", label: "Canada"),
                                  OptionChoice(value: "eu-central-1", label: "Germany (Frankfurt)"),
                                  OptionChoice(value: "eu-west-1", label: "Ireland"),
                                  OptionChoice(value: "eu-west-2", label: "United Kingdom (London)"),
                                  OptionChoice(value: "sa-east-1", label: "Brazil (São Paulo)"),
                                  OptionChoice(value: "us-east-1", label: "United States (N. Virginia)"),
                                  OptionChoice(value: "us-east-2", label: "United States (Ohio)"),
                                  OptionChoice(value: "us-west-2", label: "United States (Oregon)"),
                                  OptionChoice(value: "us-gov-west-1", label: "GovCloud (US-West)")], segmented: false),
                   defaultValue: .text("auto")),
        OptionSpec(.transcriptionIdentifyLanguage, param: "transcription-identify-language",
                   label: "Identify the spoken language automatically", group: .captions, audience: .developer,
                   applies: .live, kind: .boolean, defaultValue: .bool(false), showIf: { transcribe($0) }),
        OptionSpec(.transcriptionLanguageOptions, param: "transcription-language-options", label: "Language options",
                   help: "Comma-separated, at least two, one per language, e.g. en-US,es-US.", group: .captions,
                   audience: .developer, applies: .live, kind: .text(placeholder: "en-US,es-US", pattern: nil),
                   defaultValue: .text(""),
                   showIf: { transcribe($0) && $0.bool(.transcriptionIdentifyLanguage) }),
        OptionSpec(.transcriptionPreferredLanguage, param: "transcription-preferred-language",
                   label: "Preferred language", group: .captions, audience: .developer, applies: .live,
                   kind: .text(placeholder: "en-US", pattern: nil), defaultValue: .text(""),
                   showIf: { transcribe($0) && $0.bool(.transcriptionIdentifyLanguage) }),
        OptionSpec(.transcriptionCustomLanguageModel, param: "transcription-language-model",
                   label: "Custom language model", group: .captions, audience: .developer, applies: .live,
                   kind: .text(placeholder: "Model name (optional)", pattern: nil), defaultValue: .text(""),
                   showIf: { transcribe($0) && !$0.bool(.transcriptionIdentifyLanguage) }),
        OptionSpec(.transcriptionPartialStabilization, param: "transcription-partial-stabilization",
                   label: "Partial results stabilization", group: .captions, audience: .developer, applies: .live,
                   kind: .boolean, defaultValue: .bool(false), showIf: { transcribe($0) }),
        OptionSpec(.transcriptionStability, param: "transcription-stability", label: "Stability", group: .captions,
                   audience: .developer, applies: .live,
                   kind: .select([OptionChoice(value: "", label: "Default (high)"),
                                  OptionChoice(value: "low", label: "Low"),
                                  OptionChoice(value: "medium", label: "Medium"),
                                  OptionChoice(value: "high", label: "High")], segmented: false),
                   defaultValue: .text(""),
                   showIf: { transcribe($0) && $0.bool(.transcriptionPartialStabilization) }),
        OptionSpec(.transcriptionPiiIdentification, param: "transcription-pii-identification",
                   label: "Identify personal information (PII, or PHI for Transcribe Medical)", group: .captions,
                   audience: .developer, applies: .live, kind: .boolean, defaultValue: .bool(false),
                   showIf: { !transcribe($0) || !$0.bool(.transcriptionIdentifyLanguage) }),
        OptionSpec(.transcriptionPiiRedaction, param: "transcription-pii-redaction",
                   label: "Redact personal information (PII)", group: .captions, audience: .developer,
                   applies: .live, kind: .boolean, defaultValue: .bool(false),
                   showIf: { transcribe($0) && !$0.bool(.transcriptionIdentifyLanguage)
                       && !$0.bool(.transcriptionPiiIdentification) }),
        OptionSpec(.transcriptionPiiEntityTypes, param: "transcription-pii-entity-types", label: "PII entity types",
                   help: "Comma-separated, e.g. NAME,PHONE,SSN. Empty means all.", group: .captions,
                   audience: .developer, applies: .live, kind: .text(placeholder: "All", pattern: nil),
                   defaultValue: .text(""),
                   showIf: { transcribe($0) && !$0.bool(.transcriptionIdentifyLanguage)
                       && ($0.bool(.transcriptionPiiIdentification) || $0.bool(.transcriptionPiiRedaction)) }),
        OptionSpec(.videoMaxResolution, param: "video-max-resolution", label: "Meeting maximum camera resolution",
                   group: .meeting, audience: .developer, applies: .create,
                   kind: .select([OptionChoice(value: "none", label: "Camera video disabled"),
                                  OptionChoice(value: "hd", label: "HD 720p"),
                                  OptionChoice(value: "fhd", label: "FHD 1080p (requires max attendees)")],
                                 segmented: false),
                   defaultValue: .text("hd"), showIf: { !$0.bool(.replicaMeeting) }),
        OptionSpec(.contentMaxResolution, param: "content-max-resolution",
                   label: "Meeting maximum content share resolution", group: .meeting, audience: .developer,
                   applies: .create,
                   kind: .select([OptionChoice(value: "none", label: "Content share disabled"),
                                  OptionChoice(value: "fhd", label: "FHD 1080p"),
                                  OptionChoice(value: "uhd", label: "UHD 2160p (requires max attendees)")],
                                 segmented: false),
                   defaultValue: .text("fhd"), showIf: { !$0.bool(.replicaMeeting) }),
        OptionSpec(.maxAttendeeCount, param: "max-attendees", label: "Maximum attendees (1 - 250)", group: .meeting,
                   audience: .developer, applies: .create,
                   kind: .number(min: 1, max: 250, placeholder: "Service default"), defaultValue: .number(nil),
                   showIf: { !$0.bool(.replicaMeeting) }),
        OptionSpec(.replicaMeeting, param: "replica", label: "Create meeting as a replica",
                   help: "The meeting creation options do not apply to a replica.", group: .replica,
                   audience: .developer, applies: .create, kind: .boolean, defaultValue: .bool(false)),
        OptionSpec(.primaryMeetingId, param: "primary-meeting", label: "Primary meeting title or ID", group: .replica,
                   audience: .developer, applies: .create,
                   kind: .text(placeholder: "Primary meeting title or ID", pattern: nil), defaultValue: .text(""),
                   showIf: { $0.bool(.replicaMeeting) }),
        OptionSpec(.audioCapability, param: "audio-capability", label: "Attendee audio capability", group: .attendee,
                   audience: .developer, applies: .join, kind: .select(capabilityChoices, segmented: true),
                   defaultValue: .text("SendReceive")),
        OptionSpec(.videoCapability, param: "video-capability", label: "Attendee video capability", group: .attendee,
                   audience: .developer, applies: .join, kind: .select(capabilityChoices, segmented: true),
                   defaultValue: .text("SendReceive")),
        OptionSpec(.contentCapability, param: "content-capability", label: "Attendee content capability",
                   group: .attendee, audience: .developer, applies: .join,
                   kind: .select(capabilityChoices, segmented: true), defaultValue: .text("SendReceive")),
        OptionSpec(.developerMode, param: "dev", label: Str.developerOptions, group: .general, audience: .user,
                   applies: .live, persist: true, hidden: true, kind: .boolean, defaultValue: .bool(false)),
    ]

    static func spec(_ key: OptionKey) -> OptionSpec {
        guard let spec = all.first(where: { $0.key == key }) else {
            preconditionFailure("no option spec for \(key)")
        }
        return spec
    }

    static func spec(param: String) -> OptionSpec? {
        all.first { $0.param == param }
    }
}

/// Where preferences live (UserDefaults in the app; anything in tests).
protocol PreferenceStore: AnyObject {
    func loadString(forKey key: String) -> String?
    func storeString(_ value: String?, forKey key: String)
}

extension UserDefaults: PreferenceStore {
    func loadString(forKey key: String) -> String? { string(forKey: key) }

    func storeString(_ value: String?, forKey key: String) {
        if let value = value {
            set(value, forKey: key)
        } else {
            removeObject(forKey: key)
        }
    }
}

/// Option values with precedence defaults -> persisted -> deep link.
final class DemoConfig {
    static let keyPrefix = "amazon-chime-sdk-demo.preferences."
    private static let valuesKey = keyPrefix + "values"
    private static let nameKey = keyPrefix + "name"

    private let store: PreferenceStore
    private(set) var values: [OptionKey: OptionValue] = [:]
    /// Persisted options the user changed (what a fresh launch restores).
    private var stored: [OptionKey: OptionValue] = [:]
    private var listeners: [UUID: (OptionKey) -> Void] = [:]

    var meeting = ""
    var name = ""
    var region = ""

    init(store: PreferenceStore) {
        self.store = store
        for spec in DemoOptions.all {
            values[spec.key] = spec.defaultValue
        }
        loadPersisted()
        name = store.loadString(forKey: Self.nameKey) ?? ""
    }

    // MARK: Reading

    func value(_ key: OptionKey) -> OptionValue { values[key] ?? DemoOptions.spec(key).defaultValue }
    func bool(_ key: OptionKey) -> Bool { value(key).boolValue }
    func string(_ key: OptionKey) -> String { value(key).stringValue }
    func number(_ key: OptionKey) -> Int? { value(key).numberValue }
    var snapshot: OptionValues { OptionValues(raw: values) }

    // MARK: Writing

    /// Persisted options compare against the stored value too, so picking a value a link applied still saves it.
    func set(_ key: OptionKey, _ value: OptionValue) {
        let spec = DemoOptions.spec(key)
        let changed = values[key] != value
        let persistChanged = spec.persist && (stored[key] ?? spec.defaultValue) != value
        guard changed || persistChanged else { return }
        values[key] = value
        if persistChanged {
            if value == spec.defaultValue {
                stored.removeValue(forKey: key)
            } else {
                stored[key] = value
            }
            savePersisted()
        }
        guard changed else { return }
        for listener in listeners.values {
            listener(key)
        }
    }

    func set(_ key: OptionKey, bool: Bool) { set(key, .bool(bool)) }
    func set(_ key: OptionKey, text: String) { set(key, .text(text)) }

    @discardableResult
    func addListener(_ listener: @escaping (OptionKey) -> Void) -> UUID {
        let token = UUID()
        listeners[token] = listener
        return token
    }

    func removeListener(_ token: UUID) {
        listeners.removeValue(forKey: token)
    }

    /// Every option except developer mode back to its default; returns an undo that restores values and storage.
    func resetToDefaults() -> () -> Void {
        let previousValues = values
        let previousStored = stored
        for spec in DemoOptions.all where spec.key != .developerMode {
            set(spec.key, spec.defaultValue)
        }
        return { [weak self] in
            guard let self = self else { return }
            for (key, value) in previousValues {
                self.values[key] = value
            }
            self.stored = previousStored
            self.savePersisted()
            for spec in DemoOptions.all {
                for listener in self.listeners.values {
                    listener(spec.key)
                }
            }
        }
    }

    func rememberName(_ name: String) {
        self.name = name
        store.storeString(name, forKey: Self.nameKey)
    }

    func remembered(_ suffix: String) -> String? {
        store.loadString(forKey: Self.keyPrefix + suffix)
    }

    func remember(_ suffix: String, _ value: String?) {
        store.storeString(value, forKey: Self.keyPrefix + suffix)
    }

    // MARK: Links

    struct LinkFields {
        var meeting: String?
        var name: String?
        var region: String?
    }

    /// Applies `m`, `name`, `region` and option params. URL values are not persisted; any developer
    /// option in the link turns developer mode on for this visit.
    @discardableResult
    func apply(queryItems: [(String, String)]) -> LinkFields {
        var fields = LinkFields()
        var developerParam = false
        for (param, raw) in queryItems {
            switch param {
            case "m": fields.meeting = raw
            case "name": fields.name = raw
            case "region": fields.region = raw
            default:
                guard let spec = DemoOptions.spec(param: param), let value = spec.parse(raw) else { continue }
                values[spec.key] = value
                if spec.audience == .developer {
                    developerParam = true
                }
                for listener in listeners.values {
                    listener(spec.key)
                }
            }
        }
        if developerParam && !bool(.developerMode) {
            values[.developerMode] = .bool(true)
            for listener in listeners.values {
                listener(.developerMode)
            }
        }
        if let meeting = fields.meeting { self.meeting = meeting }
        if let region = fields.region { self.region = region }
        if let name = fields.name, !name.isEmpty { self.name = String(name.prefix(55)) }
        return fields
    }

    /// Query items of a deep link or share link; `+` is a space, as in URLSearchParams.
    static func queryItems(of url: URL) -> [(String, String)] {
        guard let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery else {
            return []
        }
        return query.split(separator: "&").compactMap { pair in
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let rawName = parts.first else { return nil }
            let decode = { (s: Substring) -> String in
                String(s).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String(s)
            }
            return (decode(rawName), parts.count > 1 ? decode(parts[1]) : "")
        }
    }

    /// `{base}?m=<title>&region=<r>` + every non-persisted option that differs from its default,
    /// + `dev=1` when developer mode is on and no developer param already implies it.
    func shareLink(base: String) -> String {
        var items: [(String, String)] = []
        if !meeting.isEmpty { items.append(("m", meeting)) }
        if !region.isEmpty { items.append(("region", region)) }
        var hasDeveloperParam = false
        for spec in DemoOptions.all where spec.key != .developerMode && !spec.persist {
            guard let param = spec.param else { continue }
            let current = value(spec.key)
            if current == spec.defaultValue || current == .number(nil) { continue }
            items.append((param, spec.serialize(current)))
            if spec.audience == .developer { hasDeveloperParam = true }
        }
        if bool(.developerMode) && !hasDeveloperParam {
            items.append(("dev", "1"))
        }
        let query = items.map { "\(DemoApi.percentEncode($0.0))=\(DemoApi.percentEncode($0.1))" }.joined(separator: "&")
        return query.isEmpty ? base : "\(base)?\(query)"
    }

    // MARK: Persistence

    private func loadPersisted() {
        guard let json = store.loadString(forKey: Self.valuesKey),
              let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: String] else {
            return
        }
        for (name, raw) in dict {
            guard let key = OptionKey(rawValue: name) else { continue }
            let spec = DemoOptions.spec(key)
            guard spec.persist, let value = spec.parse(raw) else { continue }
            stored[key] = value
            values[key] = value
        }
    }

    private func savePersisted() {
        var dict: [String: String] = [:]
        for (key, value) in stored {
            dict[key.rawValue] = DemoOptions.spec(key).serialize(value)
        }
        guard let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else {
            return
        }
        store.storeString(json, forKey: Self.valuesKey)
    }
}
