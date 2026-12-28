//
//  SampleHandler.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import AmazonChimeSDK
import ReplayKit

let appGroupId = "YOUR_APP_GROUP_ID"

let userDefaultsKeyMeetingId = "demoMeetingId"
let userDefaultsKeyExternalMeetingId = "demoExternalMeetingId"
let userDefaultsKeyCredentials = "demoMeetingCredentials"
let userDefaultsKeyUrls = "demoMeetingUrls"
let userDefaultsKeyBroadcastActive = "demoBroadcastActive"
let userDefaultsKeyOwnContentReport = "demoOwnContentReport"

class SampleHandler: RPBroadcastSampleHandler {
    let logger = ConsoleLogger(name: "SampleHandler")
    let appGroupUserDefaults = UserDefaults(suiteName: appGroupId)
    var currentMeetingSession: MeetingSession?
    var userDefaultsObserver: NSKeyValueObservation?
    var contentShare = ContentShareTracker()

    lazy var replayKitSource: ReplayKitSource = { return ReplayKitSource(logger: logger) }()

    lazy var contentShareSource: ContentShareSource = {
        let source = ContentShareSource()
        source.videoSource = replayKitSource
        return source
    }()

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        // User has requested to start the broadcast. Setup info from the UI extension can be supplied but optional.
        guard let config = getSavedMeetingSessionConfig() else {
            logger.error(msg: "Unable to recreate MeetingSessionConfiguration from Broadcast Extension")
            finishBroadcastWithError(NSError(domain: "AmazonChimeSDKDemoBroadcast", code: 0))
            return
        }
        currentMeetingSession = DefaultMeetingSession(configuration: config, logger: logger)
        currentMeetingSession?.audioVideo.addContentShareObserver(observer: self)
        let videoClip = appGroupUserDefaults?.bool(forKey: OptimizeForVideoClip.userDefaultsKey) ?? false
        replayKitSource.videoContentHint = videoClip ? .motion : .detail
        currentMeetingSession?.audioVideo.startContentShare(source: contentShareSource)
        appGroupUserDefaults?.set(true, forKey: userDefaultsKeyBroadcastActive)

        // If the meetingId is changed from the demo app, we need to observe the meetingId and stop broadcast
        userDefaultsObserver = appGroupUserDefaults?.observe(\.demoMeetingId,
                                                 options: [.new, .old]) { [weak self] (_, _) in
            guard let strongSelf = self else { return }
            strongSelf.contentShare.requestStop()
            strongSelf.appGroupUserDefaults?.set(false, forKey: userDefaultsKeyBroadcastActive)
            strongSelf.finishBroadcastWithError(NSError(domain: "AmazonChimeSDKDemoBroadcast", code: 1))
        }
    }

    override func broadcastPaused() {
        // User has requested to pause the broadcast. Samples will stop being delivered.
    }

    override func broadcastResumed() {
        // User has requested to resume the broadcast. Samples delivery will resume.
    }

    override func broadcastFinished() {
        // User has requested to finish the broadcast.
        contentShare.requestStop()
        replayKitSource.stop()
        currentMeetingSession?.audioVideo.stopContentShare()
        userDefaultsObserver?.invalidate()
        appGroupUserDefaults?.set(false, forKey: userDefaultsKeyBroadcastActive)
    }

    /// Ends the broadcast from here; iOS shows `message`.
    private func endBroadcast(_ message: String) {
        contentShare.requestStop()
        replayKitSource.stop()
        currentMeetingSession?.audioVideo.stopContentShare()
        userDefaultsObserver?.invalidate()
        appGroupUserDefaults?.set(false, forKey: userDefaultsKeyBroadcastActive)
        finishBroadcastWithError(NSError(domain: "AmazonChimeSDKDemoBroadcast", code: 2,
                                         userInfo: [NSLocalizedDescriptionKey: message]))
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        replayKitSource.processSampleBuffer(sampleBuffer: sampleBuffer, type: sampleBufferType)
    }

    // Recreate the MeetingSessionConfiguration from the active meeting in the app
    private func getSavedMeetingSessionConfig() -> MeetingSessionConfiguration? {
        guard let appGroupUserDefaults = appGroupUserDefaults else {
            logger.error(msg: "App Group User Defaults not found")
            return nil
        }
        let decoder = JSONDecoder()
        if let meetingId = appGroupUserDefaults.demoMeetingId,
           let externalMeetingId = appGroupUserDefaults.demoExternalMeetingId,
           let credentialsData = appGroupUserDefaults.demoMeetingCredentials,
           let urlsData = appGroupUserDefaults.demoMeetingUrls,
           let credentials = try? decoder.decode(MeetingSessionCredentials.self, from: credentialsData),
           let urls = try? decoder.decode(MeetingSessionURLs.self, from: urlsData) {

            return MeetingSessionConfiguration(meetingId: meetingId,
                                               externalMeetingId: externalMeetingId,
                                               credentials: credentials,
                                               urls: urls,
                                               urlRewriter: URLRewriterUtils.defaultUrlRewriter)
        }
        return nil
    }
}

extension SampleHandler: ContentShareObserver {
    func contentShareDidStart() {
        logger.info(msg: "Content share started")
        contentShare.didStart()
        DispatchQueue.main.asyncAfter(deadline: .now() + ContentShareLimit.joinTimeout) { [weak self] in
            guard let self = self else { return }
            let report = ContentPresenceReport(self.appGroupUserDefaults?.object(forKey: userDefaultsKeyOwnContentReport))
            let absent = ContentPresenceReport.saysAbsent(report, now: Date())
            guard self.contentShare.notLetIn(ownContentPresent: !absent) else { return }
            self.logger.error(msg: "The content attendee did not join; ending the broadcast")
            self.endBroadcast(Str.contentShareRefused)
        }
    }

    func contentShareDidStop(status: ContentShareStatus) {
        let stop = contentShare.stopReason
        logger.info(msg: "Content share stopped: \(status.statusCode.description), \(stop)")
        guard let message = stop.message else { return }
        endBroadcast(message)
    }
}

extension UserDefaults {
    @objc dynamic var demoMeetingId: String? {
        return string(forKey: userDefaultsKeyMeetingId)
    }
    @objc dynamic var demoExternalMeetingId: String? {
        return string(forKey: userDefaultsKeyExternalMeetingId)
    }
    @objc dynamic var demoMeetingCredentials: Data? {
        return object(forKey: userDefaultsKeyCredentials) as? Data
    }
    @objc dynamic var demoMeetingUrls: Data? {
        return object(forKey: userDefaultsKeyUrls) as? Data
    }
}
