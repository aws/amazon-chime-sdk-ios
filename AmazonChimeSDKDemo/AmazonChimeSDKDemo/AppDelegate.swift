//
//  AppDelegate.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import UIKit

@UIApplicationMain
class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_: UIApplication,
                     didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // No storyboard: the window and every screen are built in code.
        let window = UIWindow(frame: UIScreen.main.bounds)
        self.window = window
        MeetingModule.shared().install(in: window)
        window.makeKeyAndVisible()
        return true
    }

    /// `chimesdkdemo://join?m=<meeting>&region=<region>&...` (the share link's parameters).
    func application(_: UIApplication, open url: URL, options _: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        MeetingModule.shared().handle(url: url)
    }

    func applicationWillTerminate(_ application: UIApplication) {
        // If the app is force killed while a CallKit meeting is in progress,
        // provider(_: CXProvider, perform action: CXEndCallAction) will not be called,
        // so invoke isEndedHandler() directly.
        if let call = MeetingModule.shared().activeMeeting?.call {
            call.isEndedHandler?()
        } else {
            MeetingModule.shared().endActiveMeeting {}
        }
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        if let meeting = MeetingModule.shared().activeMeeting, MeetingModule.shared().root.current is MeetingViewController {
            meeting.isAppInBackground = true
        }
    }

    func applicationWillEnterForeground(_ application: UIApplication) {
        if let meeting = MeetingModule.shared().activeMeeting, meeting.isAppInBackground {
            meeting.isAppInBackground = false
        }
    }
}
