//
//  JoinRequestService.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import AmazonChimeSDK
import Foundation

/// Maps the demo server's join response and the option values onto SDK configuration objects.
enum JoinRequestService {
    static func urlRewriter(url: String) -> String {
        // Rewrite media URLs here if needed, e.g. url.replacingOccurrences(of: "example.com", with: "my.example.com")
        return url
    }

    static func sessionConfiguration(from response: JoinMeetingResponse) -> MeetingSessionConfiguration {
        MeetingSessionConfiguration(createMeetingResponse: createMeetingResponse(from: response),
                                    createAttendeeResponse: createAttendeeResponse(from: response),
                                    urlRewriter: urlRewriter)
    }

    static func createMeetingResponse(from response: JoinMeetingResponse) -> CreateMeetingResponse {
        let meeting = response.joinInfo.meeting.meeting
        return CreateMeetingResponse(meeting:
            Meeting(
                externalMeetingId: meeting.externalMeetingId,
                mediaPlacement: MediaPlacement(
                    audioFallbackUrl: meeting.mediaPlacement.audioFallbackUrl ?? "",
                    audioHostUrl: meeting.mediaPlacement.audioHostUrl,
                    signalingUrl: meeting.mediaPlacement.signalingUrl,
                    turnControlUrl: meeting.mediaPlacement.turnControlUrl ?? "",
                    eventIngestionUrl: meeting.mediaPlacement.eventIngestionUrl
                ),
                meetingFeatures: MeetingFeatures(
                    video: meeting.meetingFeatures?.video?.maxResolution,
                    content: meeting.meetingFeatures?.content?.maxResolution
                ),
                mediaRegion: meeting.mediaRegion,
                meetingId: meeting.meetingId,
                primaryMeetingId: meeting.primaryMeetingId
            )
        )
    }

    static func createAttendeeResponse(from response: JoinMeetingResponse) -> CreateAttendeeResponse {
        let attendee = response.joinInfo.attendee.attendee
        return CreateAttendeeResponse(attendee: Attendee(attendeeId: attendee.attendeeId,
                                                         externalUserId: attendee.externalUserId,
                                                         joinToken: attendee.joinToken))
    }

    static func audioMode(_ value: String) -> AudioMode {
        switch value {
        case "mono48k": return .mono48K
        case "mono16k": return .mono16K
        default: return .stereo48K
        }
    }

    static func audioDeviceCapabilities(_ devices: AudioDevicesOption) -> AudioDeviceCapabilities {
        switch devices {
        case .inputAndOutput: return .inputAndOutput
        case .outputOnly: return .outputOnly
        case .neither: return .none
        }
    }

    static func callKitOption(_ value: String) -> CallKitOption {
        switch value {
        case "incoming": return .incoming
        case "outgoing": return .outgoing
        default: return .disabled
        }
    }

    static func logLevel(_ value: String) -> LogLevel {
        switch value {
        case "info": return .INFO
        case "warn": return .FAULT
        case "error": return .ERROR
        case "off": return .OFF
        default: return .DEBUG
        }
    }

    /// Audio mode, audio devices, redundancy, reconnect timeout and CallKit from the options; the camera cap from the meeting's features.
    static func audioVideoConfiguration(values: OptionValues, configuration: MeetingSessionConfiguration) -> AudioVideoConfiguration {
        let meetingMax = configuration.meetingFeatures.videoMaxResolution
        let videoMaxResolution: VideoResolution
        if meetingMax == VideoResolution.videoDisabled || meetingMax == VideoResolution.videoResolutionHD
            || meetingMax == VideoResolution.videoResolutionFHD {
            videoMaxResolution = meetingMax
        } else {
            videoMaxResolution = AudioVideoConfiguration.defaultVideoMaxResolution
        }
        return AudioVideoConfiguration(audioMode: audioMode(values.string(.audioMode)),
                                       audioDeviceCapabilities: audioDeviceCapabilities(AudioDevicesOption(values)),
                                       callKitEnabled: callKitOption(values.string(.callKit)) != .disabled,
                                       enableAudioRedundancy: !values.bool(.disableAudioRedundancy),
                                       videoMaxResolution: videoMaxResolution,
                                       reconnectTimeoutMs: values.number(.reconnectTimeoutMs)
                                           ?? AudioVideoConfiguration.defaultReconnectTimeoutMs)
    }
}
