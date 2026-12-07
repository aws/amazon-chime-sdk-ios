//
//  DefaultContentShareVideoClientControllerTests.swift
//  AmazonChimeSDK
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

@testable import AmazonChimeSDK
import AmazonChimeSDKMedia
import XCTest

class DefaultContentShareVideoClientControllerTests: CommonTestCase {
    var videoClientMock: VideoClientProtocolSpy!
    var videoSourceMock: VideoSourceSpy!
    var clientMetricsLollectorMock: ClientMetricsCollectorSpy!
    var eventAnalyticsControllerMock: EventAnalyticsControllerSpy!
    var defaultContentShareVideoClientController: DefaultContentShareVideoClientController!
    var defaultContentShareVideoClientControllerNone: DefaultContentShareVideoClientController!
    var defaultContentShareVideoClientControllerHigh: DefaultContentShareVideoClientController!

    override func setUp() {
        super.setUp()

        videoClientMock = VideoClientProtocolSpy()
        videoSourceMock = VideoSourceSpy()
        eventAnalyticsControllerMock = EventAnalyticsControllerSpy()
        loggerMock = LoggerSpy()
        clientMetricsLollectorMock = ClientMetricsCollectorSpy()
        defaultContentShareVideoClientController =
            DefaultContentShareVideoClientController(videoClient: videoClientMock,
                                                     configuration: meetingSessionConfigurationMock,
                                                     logger: loggerMock,
                                                     clientMetricsCollector: clientMetricsLollectorMock,
                                                     eventAnalyticsController: eventAnalyticsControllerMock)
        defaultContentShareVideoClientControllerNone =
            DefaultContentShareVideoClientController(videoClient: videoClientMock,
                                                     configuration: meetingSessionConfigurationMockNone,
                                                     logger: loggerMock,
                                                     clientMetricsCollector: clientMetricsLollectorMock,
                                                     eventAnalyticsController: eventAnalyticsControllerMock)
        defaultContentShareVideoClientControllerHigh =
            DefaultContentShareVideoClientController(videoClient: videoClientMock,
                                                     configuration: meetingSessionConfigurationMockHigh,
                                                     logger: loggerMock,
                                                     clientMetricsCollector: clientMetricsLollectorMock,
                                                     eventAnalyticsController: eventAnalyticsControllerMock)

        videoSourceMock.videoContentHint = VideoContentHint.text
    }

    func testStartVideoShareWithContentMaxResolutionNone() {
        defaultContentShareVideoClientControllerNone.startVideoShare(source: videoSourceMock)

        verify(videoClientMock.startCalls, never()) {
            $0.callId == self.meetingId && $0.token == self.joinToken && $0.sending == false
        }
        verify(videoClientMock.setExternalVideoSourceCalls, never())
        verifyEqual(videoClientMock.setSendingCalls, never(), to: true)
    }

    func testStartVideoShareWithContentMaxResolutionUHD() {
        defaultContentShareVideoClientControllerHigh.startVideoShare(source: videoSourceMock)

        verify(videoClientMock.startCalls) {
            $0.callId == self.meetingId && $0.token == self.joinToken && $0.sending == false
        }
        verify(videoClientMock.setExternalVideoSourceCalls)
        verifyEqual(videoClientMock.setMaxBitRateKbpsCalls, to: VideoBitrateConstants().contentHighResolutionBitrateKbps)
        verifyEqual(videoClientMock.setContentMaxResolutionUHDCalls, to: true)
        verifyEqual(videoClientMock.setSendingCalls, to: true)
    }

    func testStartVideoShareFirstTime() {
        defaultContentShareVideoClientController.startVideoShare(source: videoSourceMock)

        verify(videoClientMock.startCalls) {
            $0.callId == self.meetingId && $0.token == self.joinToken && $0.sending == false
        }
        verify(videoClientMock.setExternalVideoSourceCalls)
        verifyEqual(videoClientMock.setSendingCalls, to: true)
    }

    func testStartVideoShareWithConfig() {
        let config = LocalVideoConfiguration(maxBitRateKbps: 300)
        defaultContentShareVideoClientController.startVideoShare(source: videoSourceMock, config: config)

        verify(videoClientMock.setExternalVideoSourceCalls)
        verifyEqual(videoClientMock.setSendingCalls, to: true)
        verifyEqual(videoClientMock.setMaxBitRateKbpsCalls, to: UInt32(300))
    }

    func testStartVideoShareAfterStart() {
        videoClientMock.startHandler = {
            self.defaultContentShareVideoClientController.videoClientDidConnect(nil, controlStatus: 1)
        }
        videoClientMock.stopHandler = {
            self.defaultContentShareVideoClientController.videoClientDidStop(nil)
        }

        defaultContentShareVideoClientController.startVideoShare(source: videoSourceMock)
        defaultContentShareVideoClientController.startVideoShare(source: videoSourceMock)

        verify(videoClientMock.startCalls) {
            $0.callId == self.meetingId && $0.token == self.joinToken && $0.sending == false
        }
        verify(videoClientMock.setExternalVideoSourceCalls, times(2))
        verifyEqual(videoClientMock.setSendingCalls, times(2), to: true)
    }

    func testStopVideoShareAfterStart() {
        videoClientMock.startHandler = {
            self.defaultContentShareVideoClientController.videoClientDidConnect(nil, controlStatus: 1)
        }
        videoClientMock.stopHandler = {
            self.defaultContentShareVideoClientController.videoClientDidStop(nil)
        }

        defaultContentShareVideoClientController.startVideoShare(source: videoSourceMock)
        defaultContentShareVideoClientController.stopVideoShare()

        verifyEqual(videoClientMock.setSendingCalls, to: false)
        verify(videoClientMock.stopCallCount)
        verify(eventAnalyticsControllerMock.publishEventCalls) { $0.name == .contentShareStopped }
    }

    func testStopVideoShareAfterStart_DetachesTheSource() {
        videoClientMock.startHandler = {
            self.defaultContentShareVideoClientController.videoClientDidConnect(nil, controlStatus: 1)
        }
        videoClientMock.stopHandler = {
            self.defaultContentShareVideoClientController.videoClientDidStop(nil)
        }

        defaultContentShareVideoClientController.startVideoShare(source: videoSourceMock)
        defaultContentShareVideoClientController.stopVideoShare()

        XCTAssertEqual(videoSourceMock.addVideoSinkCalls.count, 1)
        guard let adapter = videoSourceMock.addVideoSinkCalls.first else { return XCTFail("no sink added") }
        XCTAssertTrue(videoSourceMock.removeVideoSinkCalls.contains { $0 === adapter })
    }

    func testStartVideoShareAfterStop_UsesANewAdapter() {
        videoClientMock.startHandler = {
            self.defaultContentShareVideoClientController.videoClientDidConnect(nil, controlStatus: 1)
        }
        videoClientMock.stopHandler = {
            self.defaultContentShareVideoClientController.videoClientDidStop(nil)
        }

        defaultContentShareVideoClientController.startVideoShare(source: videoSourceMock)
        defaultContentShareVideoClientController.stopVideoShare()
        defaultContentShareVideoClientController.startVideoShare(source: videoSourceMock)

        XCTAssertEqual(videoClientMock.setExternalVideoSourceCalls.count, 2)
        guard let first = videoClientMock.setExternalVideoSourceCalls.first ?? nil,
              let second = videoClientMock.setExternalVideoSourceCalls.last ?? nil else {
            return XCTFail("no external video source set")
        }
        XCTAssertFalse(first === second)
        XCTAssertEqual(videoSourceMock.addVideoSinkCalls.count, 2)
    }

    func testStopVideoShareBeforeStart() {
        defaultContentShareVideoClientController.stopVideoShare()

        verifyEqual(videoClientMock.setSendingCalls, never(), to: false)
        verify(videoClientMock.stopCallCount, never())
    }
    
    func testVideoClientDidReceiveEvent_ShouldPublishSignalingDroppedEvent_WhenEventTypeIsSignalingDropped() {
        let event: video_client_event = video_client_event(timestamp: 1,
                                                           event_type: VIDEO_CLIENT_EVENT_TYPE_SIGNALING_DROPPED,
                                                           signaling_dropped_error: VIDEO_CLIENT_SIGNALING_DROPPED_ERROR_INTERNAL_SERVER_ERROR,
                                                           signaling_open_duration_ms: 123,
                                                           ice_gathering_duration_ms: 0)
                 let mediaVideoClientMock = VideoClientMock()
        
        defaultContentShareVideoClientController.videoClient(mediaVideoClientMock, didReceive: event)
        
        let captured = verify(eventAnalyticsControllerMock.publishEventCalls) {
            $0.name == .contentShareSignalingDropped
        }
        
        let error = captured?.attributes?[EventAttributeName.signalingDroppedError] as? SignalingDroppedError
        XCTAssertEqual(error, SignalingDroppedError.internalServerError)
    }
    
    func testVideoClientDidReceiveEvent_ShouldPublishSignalingOpenedEvent_WhenEventTypeIsSignalingOpened() {
        let event: video_client_event = video_client_event(timestamp: 1,
                                                           event_type: VIDEO_CLIENT_EVENT_TYPE_SIGNALING_OPENED,
                                                           signaling_dropped_error: VIDEO_CLIENT_SIGNALING_DROPPED_ERROR_INTERNAL_SERVER_ERROR,
                                                           signaling_open_duration_ms: 123,
                                                           ice_gathering_duration_ms: 0)
                 let mediaVideoClientMock = VideoClientMock()
        
        defaultContentShareVideoClientController.videoClient(mediaVideoClientMock, didReceive: event)
        
        let captured = verify(eventAnalyticsControllerMock.publishEventCalls) {
            $0.name == .contentShareSignalingOpened
        }
        
        let duration = captured?.attributes?[EventAttributeName.signalingOpenDurationMs] as? Int64
        XCTAssertEqual(duration, 123)
    }
    
    func testVideoClientDidReceiveEvent_ShouldPublishIceGatheringCompleted_WhenEventTypeIsIceGatheringCompleted() {
        let event: video_client_event = video_client_event(timestamp: 1,
                                                           event_type: VIDEO_CLIENT_EVENT_TYPE_ICE_GATHERING_COMPLETED,
                                                           signaling_dropped_error: VIDEO_CLIENT_SIGNALING_DROPPED_ERROR_INTERNAL_SERVER_ERROR,
                                                           signaling_open_duration_ms: 123,
                                                           ice_gathering_duration_ms: 456)
                 let mediaVideoClientMock = VideoClientMock()
        
        defaultContentShareVideoClientController.videoClient(mediaVideoClientMock, didReceive: event)
        
        let captured = verify(eventAnalyticsControllerMock.publishEventCalls) {
            $0.name == .contentShareIceGatheringCompleted
        }
        
        let duration = captured?.attributes?[EventAttributeName.iceGatheringDurationMs] as? Int64
        XCTAssertEqual(duration, 456)
    }
    
    func testStartVideoShare_ShouldPublishContentShareStartRequestedEvent() {
        defaultContentShareVideoClientController.startVideoShare(source: videoSourceMock)

        verify(eventAnalyticsControllerMock.publishEventCalls) { $0.name == .contentShareStartRequested }
    }
    
    func testVideoClientDidConnect_ShouldPublishContentShareStartedEvent() {
        defaultContentShareVideoClientController.videoClientDidConnect(nil, controlStatus: 0)

        verify(eventAnalyticsControllerMock.publishEventCalls) { $0.name == .contentShareStarted }
    }
    
    func testVideoClientDidFail_ShouldPublishContentShareFailedEvent() {
                 defaultContentShareVideoClientController.videoClientDidFail(nil,
                                                                    status: VIDEO_CLIENT_ERR_PROXY_AUTHENTICATION_FAILED,
                                                                    controlStatus: 0)
        
        let captured = verify(eventAnalyticsControllerMock.publishEventCalls) { $0.name == .contentShareFailed }
        
        let error = captured?.attributes?[EventAttributeName.contentShareError] as? VideoClientFailedError
        XCTAssertEqual(error, VideoClientFailedError.authenticationFailed)
    }
    
    func testVideoClientDidStop_ShouldPublishContentShareStoppedEvent() {
        defaultContentShareVideoClientController.videoClientDidStop(nil)

        verify(eventAnalyticsControllerMock.publishEventCalls) { $0.name == .contentShareStopped }
    }
}
