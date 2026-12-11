//
//  BroadcastScreenCaptureModel.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import AmazonChimeSDK
import Foundation
import UIKit

class BroadcastScreenCaptureModel {
    let meetingSessionConfig: MeetingSessionConfiguration
    let appGroupUserDefaults = UserDefaults(suiteName: AppConfiguration.appGroupId)
    let userDefaultsKeyMeetingId = "demoMeetingId"
    let userDefaultsKeyExternalMeetingId = "demoExternalMeetingId"
    let userDefaultsKeyCredentials = "demoMeetingCredentials"
    let userDefaultsKeyUrls = "demoMeetingUrls"
    let userDefaultsKeyBroadcastActive = "demoBroadcastActive"
    let userDefaultsKeyOwnContentReport = "demoOwnContentReport"
    let logger = ConsoleLogger(name: "BroadcastScreenCaptureModel")
    /// The broadcast extension started or finished a broadcast.
    var onActiveChange: (() -> Void)?
    private var activeObserver: NSKeyValueObservation?
    private var captureObserver: NSObjectProtocol?

    var isBlocked = true {
        willSet(newValue) {
            if newValue == isBlocked {
                return
            }
            if newValue {
                deleteMeetingSessionConfigFromUserDefaults()
            } else {
                saveMeetingSessionConfigToUserDefaults()
            }
        }
    }

    init(meetingSessionConfig: MeetingSessionConfiguration) {
        self.meetingSessionConfig = meetingSessionConfig
        appGroupUserDefaults?.set(false, forKey: userDefaultsKeyBroadcastActive)
        appGroupUserDefaults?.removeObject(forKey: userDefaultsKeyOwnContentReport)
        activeObserver = appGroupUserDefaults?.observe(\.demoBroadcastActive, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.onActiveChange?() }
        }
        captureObserver = NotificationCenter.default.addObserver(forName: UIScreen.capturedDidChangeNotification,
                                                                 object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            if !UIScreen.main.isCaptured {
                self.appGroupUserDefaults?.set(false, forKey: self.userDefaultsKeyBroadcastActive)
            }
            self.onActiveChange?()
        }
    }

    deinit {
        activeObserver?.invalidate()
        if let observer = captureObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// The broadcast extension is broadcasting this meeting, from its start until it finishes.
    var isActive: Bool {
        appGroupUserDefaults?.bool(forKey: userDefaultsKeyBroadcastActive) ?? false
    }

    /// Whether your content attendee is in the meeting, now; the broadcast extension reads it for its join check.
    func reportOwnContent(present: Bool) {
        appGroupUserDefaults?.set(ContentPresenceReport(present: present, at: Date()).stored, forKey: userDefaultsKeyOwnContentReport)
    }

    // Broadcast extension is retrieving data from shared App Group User Defaults
    // to recreate the MeetingSessionConfig and share device level content.
    // See AmazonChimeSDKDemoBroadcast/SampleHandler for more details.
    private func saveMeetingSessionConfigToUserDefaults() {
        guard let appGroupUserDefaults = appGroupUserDefaults else {
            logger.error(msg: "App Group User Defaults not found")
            return
        }
        appGroupUserDefaults.set(meetingSessionConfig.meetingId, forKey: userDefaultsKeyMeetingId)
        appGroupUserDefaults.set(meetingSessionConfig.externalMeetingId ?? "", forKey: userDefaultsKeyExternalMeetingId)
        let encoder = JSONEncoder()
        if let credentials = try? encoder.encode(meetingSessionConfig.credentials) {
            appGroupUserDefaults.set(credentials, forKey: userDefaultsKeyCredentials)
        }
        if let urls = try? encoder.encode(meetingSessionConfig.urls) {
            appGroupUserDefaults.set(urls, forKey: userDefaultsKeyUrls)
        }
    }

    private func deleteMeetingSessionConfigFromUserDefaults() {
        guard let appGroupUserDefaults = appGroupUserDefaults else {
            logger.error(msg: "App Group User Defaults not found")
            return
        }
        appGroupUserDefaults.removeObject(forKey: userDefaultsKeyMeetingId)
        appGroupUserDefaults.removeObject(forKey: userDefaultsKeyExternalMeetingId)
        appGroupUserDefaults.removeObject(forKey: userDefaultsKeyCredentials)
        appGroupUserDefaults.removeObject(forKey: userDefaultsKeyUrls)
    }
}

extension UserDefaults {
    @objc dynamic var demoBroadcastActive: Bool {
        return bool(forKey: "demoBroadcastActive")
    }
}
