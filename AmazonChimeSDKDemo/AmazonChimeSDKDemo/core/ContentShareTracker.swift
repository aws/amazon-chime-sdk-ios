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

/// "Optimize for video clip": a share gives the SDK the motion content hint instead of its source's
/// default (text for this app, detail for the screen). The hint is read when a share starts.
enum OptimizeForVideoClip {
    /// App Group key the app writes and the broadcast extension reads when its share starts.
    static let userDefaultsKey = "demoOptimizeForVideoClip"

    static func detail(sharing: Bool) -> String? {
        sharing ? Str.takesEffectNextShare : nil
    }
}

/// What the app last told the broadcast extension about your content attendee, and when.
struct ContentPresenceReport: Equatable {
    /// Seconds after which a report may come from an app that is suspended or no longer running.
    static let maxAge: TimeInterval = 3

    let present: Bool
    let at: Date

    init(present: Bool, at: Date) {
        self.present = present
        self.at = at
    }

    /// From `stored`, as read back from user defaults.
    init?(_ value: Any?) {
        guard let dictionary = value as? [String: Any], let present = dictionary["present"] as? Bool,
              let at = dictionary["at"] as? TimeInterval else { return nil }
        self.init(present: present, at: Date(timeIntervalSince1970: at))
    }

    var stored: [String: Any] {
        ["present": present, "at": at.timeIntervalSince1970]
    }

    /// Only a report of absence written within `maxAge` before `now` counts; a missing or stale report
    /// does not.
    static func saysAbsent(_ report: ContentPresenceReport?, now: Date) -> Bool {
        guard let report = report, !report.present else { return false }
        let age = now.timeIntervalSince(report.at)
        return age >= 0 && age <= maxAge
    }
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
