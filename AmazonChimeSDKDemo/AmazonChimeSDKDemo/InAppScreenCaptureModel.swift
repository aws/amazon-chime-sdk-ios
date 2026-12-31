//
//  InAppScreenCaptureModel.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import AmazonChimeSDK
import Foundation

/// "Share this app": an `InAppScreenCaptureSource` feeding the meeting's content share. Every share gets a
/// fresh capture source, and a new share starts only after the previous one has fully stopped (its
/// capture, then its content share), so two shares never overlap.
class InAppScreenCaptureModel {
    let logger = ConsoleLogger(name: "InAppScreenCaptureModel")
    let contentShareController: ContentShareController
    var isSharingHandler: ((Bool) -> Void)?
    /// The meeting refused or ended the share; called after `isSharing` turned false.
    var stoppedHandler: ((ContentShareStop) -> Void)?
    var optimizeForVideoClip = false

    /// The current share's capture source.
    private(set) var inAppScreenCaptureSource: InAppScreenCaptureSource?
    /// The current share is stopping; `startWhenStopped` starts the next one once it has.
    private var stopping = false
    private var startWhenStopped = false
    /// Between `startContentShare` and its `contentShareDidStop`.
    private var contentShareRunning = false
    private var contentShare = ContentShareTracker()
    private var stopFallback: DispatchWorkItem?

    var isSharing = false {
        willSet(newValue) {
            if newValue == isSharing {
                return
            }
            if newValue {
                if stopping {
                    startWhenStopped = true
                } else {
                    beginCapture()
                }
            } else {
                startWhenStopped = false
                endShare()
            }
        }
        didSet {
            if isSharing != oldValue {
                isSharingHandler?(isSharing)
            }
        }
    }

    init(contentShareController: ContentShareController) {
        self.contentShareController = contentShareController
        self.contentShareController.addContentShareObserver(observer: self)
    }

    private func beginCapture() {
        let source = InAppScreenCaptureSource(logger: logger)
        if optimizeForVideoClip {
            source.videoContentHint = .motion
        }
        source.addCaptureSourceObserver(observer: self)
        inAppScreenCaptureSource = source
        source.start()
    }

    /// Stops the capture; the content share stops after it, then `finishStopping`.
    private func endShare() {
        guard !stopping, let source = inAppScreenCaptureSource else { return }
        stopping = true
        // A callback that never comes must not block the next share.
        let fallback = DispatchWorkItem { [weak self] in
            guard let self = self, self.stopping else { return }
            self.logger.error(msg: "In-app share did not report its stop; continuing")
            self.finishStopping()
        }
        stopFallback = fallback
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: fallback)
        source.stop()
    }

    private func finishStopping() {
        stopFallback?.cancel()
        stopFallback = nil
        inAppScreenCaptureSource?.removeCaptureSourceObserver(observer: self)
        inAppScreenCaptureSource = nil
        contentShareRunning = false
        stopping = false
        if startWhenStopped {
            startWhenStopped = false
            beginCapture()
        }
    }

    /// Stops a share the meeting did not let in (`ContentShareTracker.notLetIn`), as a refusal.
    func refuseIfNotLetIn(ownContentPresent: Bool) {
        guard isSharing, !stopping, contentShareRunning, contentShare.notLetIn(ownContentPresent: ownContentPresent) else { return }
        isSharing = false
        stoppedHandler?(.refused)
    }

    /// Removes this model's content share observer; call when the meeting ends.
    func detach() {
        contentShareController.removeContentShareObserver(observer: self)
    }

    /// The capture ended (asked for or not): the content share stops next.
    private func captureEnded() {
        // A share asked for while this one was stopping waits in `startWhenStopped`; only an end nobody
        // asked for turns sharing off.
        if isSharing && !stopping {
            isSharing = false
        }
        if contentShareRunning {
            contentShareController.stopContentShare()
        } else {
            finishStopping()
        }
    }
}

extension InAppScreenCaptureModel: CaptureSourceObserver {
    func captureDidStart() {
        logger.info(msg: "InAppScreenCaptureSource did start")
        guard let source = inAppScreenCaptureSource else { return }
        if stopping {
            // Stopped while it was starting: stop the capture that just came up.
            source.stop()
            return
        }
        let contentShareSource = ContentShareSource()
        contentShareSource.videoSource = source
        contentShareRunning = true
        contentShare = ContentShareTracker()
        contentShareController.startContentShare(source: contentShareSource)
    }

    func captureDidStop() {
        logger.info(msg: "InAppScreenCaptureSource did stop")
        captureEnded()
    }

    func captureDidFail(error: CaptureSourceError) {
        logger.error(msg: "InAppScreenCaptureSource did fail: \(error.description)")
        captureEnded()
    }
}

extension InAppScreenCaptureModel: ContentShareObserver {
    func contentShareDidStart() {
        logger.info(msg: "InAppScreenCaptureSource: contentShareDidStart")
        contentShare.didStart()
    }

    func contentShareDidStop(status: ContentShareStatus) {
        logger.info(msg: "InAppScreenCaptureSource: contentShareDidStop")
        let wasRunning = contentShareRunning
        contentShareRunning = false
        if stopping {
            finishStopping()
        } else if wasRunning {
            // Stopped from outside (refused, failed, replaced): stop the capture too.
            let stop = contentShare.stopReason
            isSharing = false
            stoppedHandler?(stop)
        }
    }
}
