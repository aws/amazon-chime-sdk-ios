//
//  Call.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import UIKit

class Call {
    static let maxIncomingCallAnswerTime = 30.0

    let uuid: UUID
    let handle: String
    let isOutgoing: Bool
    /// Shown as a video call in the system call UI and Recents.
    var hasVideo = true

    private var endCallBackgroundTaskId: UIBackgroundTaskIdentifier = .invalid

    var isOnHold = false {
        didSet {
            isOnHoldHandler?(isOnHold)
        }
    }

    var isMuted = false {
        didSet {
            isMutedHandler?(isMuted)
        }
    }

    var isUnansweredCallTimerActive = false {
        didSet {
            if isUnansweredCallTimerActive {
                endCallBackgroundTaskId = UIApplication.shared.beginBackgroundTask(expirationHandler: nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + Call.maxIncomingCallAnswerTime) { [weak self] in
                    guard let strongSelf = self else { return }
                    if strongSelf.endCallBackgroundTaskId != .invalid {
                        strongSelf.isUnansweredHandler?()
                        strongSelf.isUnansweredCallTimerActive = false
                    }
                }
            } else {
                UIApplication.shared.endBackgroundTask(endCallBackgroundTaskId)
                endCallBackgroundTaskId = .invalid
            }
        }
    }

    var isConnectingHandler: (() -> Void)?
    var isConnectedHandler: (() -> Void)?
    var isReadytoConfigureHandler: (() -> Void)?
    var isAudioSessionActiveHandler: (() -> Void)?
    var isEndedHandler: (() -> Void)?
    /// CallKit refused to start or report the call (for example under Do Not Disturb).
    var isRefusedHandler: ((Error) -> Void)?
    var isOnHoldHandler: ((Bool) -> Void)?
    var isMutedHandler: ((Bool) -> Void)?
    var isUnansweredHandler: (() -> Void)?

    init(uuid: UUID, handle: String, isOutgoing: Bool) {
        self.uuid = uuid
        self.handle = handle
        self.isOutgoing = isOutgoing
    }
}
