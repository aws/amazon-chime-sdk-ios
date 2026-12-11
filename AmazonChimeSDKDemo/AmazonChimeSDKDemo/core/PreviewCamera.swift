//
//  PreviewCamera.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import Foundation

/// A camera preview that runs the camera while it shows, even when your video is off, and stops only
/// a camera it started and that is not sending when the preview hides.
struct PreviewCamera {
    enum Action: Equatable {
        case none, start, stop
    }

    private(set) var startedCamera = false

    mutating func update(showing: Bool, cameraRunning: Bool, sending: Bool) -> Action {
        if showing {
            guard !cameraRunning, !startedCamera else { return .none }
            startedCamera = true
            return .start
        }
        guard startedCamera else { return .none }
        startedCamera = false
        return sending ? .none : .stop
    }
}
