//
//  ContentShareTracker.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import Foundation

enum ContentShareLimit {
    /// How many people can share content in a meeting at once.
    static let maxShares = 2
    /// Seconds after `contentShareDidStart` by which your content attendee has joined a share the meeting let in.
    static let joinTimeout: TimeInterval = 10
}

/// Why a content share stopped: you stopped it, the meeting refused it (it stopped before it started,
/// or it started but the meeting never let it in), or its connection failed after it started.
enum ContentShareStop: Equatable {
    case requested, refused, failed

    /// What to tell the user; nil when you stopped it.
    var message: String? {
        switch self {
        case .requested: return nil
        case .refused: return Str.contentShareRefused
        case .failed: return Str.contentShareFailed
        }
    }
}

/// One content share, from `startContentShare` to its `contentShareDidStop`.
struct ContentShareTracker {
    private var started = false
    private var stopRequested = false

    mutating func didStart() {
        started = true
    }

    mutating func requestStop() {
        stopRequested = true
    }

    var stopReason: ContentShareStop {
        if stopRequested { return .requested }
        return started ? .failed : .refused
    }

    /// Checked `ContentShareLimit.joinTimeout` after `didStart`: a running share whose content attendee
    /// has not joined was not let in.
    func notLetIn(ownContentPresent: Bool) -> Bool {
        started && !stopRequested && !ownContentPresent
    }
}
