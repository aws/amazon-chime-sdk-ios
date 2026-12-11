//
//  ContentShareTracker.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import Foundation

/// Why a content share stopped: you stopped it, the meeting refused it before it started (for example,
/// the meeting already has as many content shares as it allows), or it ended after it started.
enum ContentShareStop: Equatable {
    case requested, refused, ended

    /// What to tell the user; nil when you stopped it.
    var message: String? {
        switch self {
        case .requested: return nil
        case .refused: return Str.contentShareRefused
        case .ended: return Str.contentShareEnded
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
        return started ? .ended : .refused
    }
}
