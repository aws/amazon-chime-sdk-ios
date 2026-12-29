//
//  DefaultCameraCaptureSource.swift
//  AmazonChimeSDK
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import AVFoundation
import Foundation
import UIKit

@objc(AWSChimeDefaultCameraCaptureSource)
@objcMembers public class DefaultCameraCaptureSource: NSObject, CameraCaptureSource {
    public var videoContentHint: VideoContentHint = .motion
    private let logger: Logger
    private let cameraLock = NSLock()
    private let deviceType = AVCaptureDevice.DeviceType.builtInWideAngleCamera
    private let sinks = ConcurrentMutableSet()
    private let captureSourceObservers = ConcurrentMutableSet()
    private let output = AVCaptureVideoDataOutput()
    private let captureQueue = DispatchQueue(label: "captureQueue")
    private static let defaultCaptureFormat = VideoCaptureFormat(width: Constants.maxSupportedVideoWidth,
                                                                 height: Constants.maxSupportedVideoHeight,
                                                                 maxFrameRate: Constants.maxSupportedVideoFrameRate)

    private var session = AVCaptureSession()
    private var orientation = UIInterfaceOrientation.portrait
    private var captureDevice: AVCaptureDevice?
    private var eventAnalyticsController: EventAnalyticsController?

    public init(logger: Logger) {
        self.logger = logger
        super.init()

        device = MediaDevice.listVideoDevices().first { mediaDevice in
            mediaDevice.type == MediaDeviceType.videoFrontCamera
        }
        captureDevice = AVCaptureDevice.default(deviceType,
                                               for: .video,
                                               position: .front)

        let notificationCenter = NotificationCenter.default
        notificationCenter.addObserver(self,
                                       selector: #selector(deviceOrientationDidChange),
                                       name: UIDevice.orientationDidChangeNotification,
                                       object: nil)
        
        notificationCenter.addObserver(self,
                                       selector: #selector(handleWasInterrupted(_:)),
                                       name: .AVCaptureSessionWasInterrupted,
                                       object: nil)

        notificationCenter.addObserver(self,
                                       selector: #selector(handleInterruptionEnded(_:)),
                                       name: .AVCaptureSessionInterruptionEnded,
                                       object: nil)
    }

    deinit {
        if torchEnabled {
            torchEnabled = false
        }
        if session.isRunning {
            session.stopRunning()
        }
        NotificationCenter.default.removeObserver(self)
    }

    // TODO: `device` is being initialize twice: here and in init(), assess if this is needed
    public var device: MediaDevice? = MediaDevice.listVideoDevices().first {
        didSet {
            guard let device = device else { return }
            let isUsingFrontCamera = device.type == .videoFrontCamera
            captureDevice = AVCaptureDevice.default(deviceType,
                                                    for: .video,
                                                    position: isUsingFrontCamera ? .front : .back)
            if session.isRunning {
                start() // Restart
            }
            
            eventAnalyticsController?.publishEvent(name: .videoInputSelected,
                                                   attributes: [
                                                    EventAttributeName.videoDeviceType: device.type.description
                                                   ], notifyObservers: false)
        }
    }

    public var format: VideoCaptureFormat = defaultCaptureFormat {
        didSet {
            if captureDevice != nil, session.isRunning {
                start() // Restart
            }
        }
    }

    public var torchEnabled: Bool = false {
        didSet {
            if let captureDevice = captureDevice, torchAvailable {
                do {
                    try captureDevice.lockForConfiguration()
                    if torchEnabled {
                        captureDevice.torchMode = .on
                    } else {
                        captureDevice.torchMode = .off
                    }
                    captureDevice.unlockForConfiguration()
                } catch {
                    logger.error(msg: "Unable to set torch on current camera. Error: \(error.localizedDescription)")
                }
            } else {
                torchEnabled = false
                logger.info(msg: "Torch is not available on current camera.")
            }
        }
    }

    /// Keeps the camera running while the app is multitasking, for example in Picture in Picture or Split
    /// View, where `isMultitaskingCameraAccessSupported` is true. Off by default. Use it with your own
    /// `DefaultCameraCaptureSource` passed to `startLocalVideo(source:)`.
    ///
    /// Set it on the thread or queue that starts and stops the camera: a running camera restarts on the
    /// calling thread to apply a change, which blocks that thread while the session starts.
    public var isMultitaskingCameraAccessEnabled: Bool = false {
        didSet {
            guard isMultitaskingCameraAccessEnabled != oldValue else { return }
            cameraLock.lock()
            let running = captureDevice != nil && session.isRunning
            cameraLock.unlock()
            // `start()` takes the lock itself.
            if running {
                start() // Restart
            }
        }
    }

    /// Whether this device and app can keep the camera running while multitasking (iOS 16 and later).
    /// Safe to read from any thread.
    public var isMultitaskingCameraAccessSupported: Bool {
        return Self.multitaskingCameraAccessSupported
    }

    // Depends on the device and the app, not on a session's inputs, so it is read once from a session of
    // its own rather than from `session`, which `start()` replaces on the thread that calls it.
    private static let multitaskingCameraAccessSupported: Bool = {
        if #available(iOS 16.0, *) {
            return AVCaptureSession().isMultitaskingCameraAccessSupported
        }
        return false
    }()

    /// Expose current capture device's torch availability
    public var torchAvailable: Bool {
        guard let captureDevice = captureDevice else {
            return false
        }

        return captureDevice.hasTorch && captureDevice.isTorchAvailable
    }

    public func addVideoSink(sink: VideoSink) {
        sinks.add(sink)
    }

    public func removeVideoSink(sink: VideoSink) {
        sinks.remove(sink)
    }

    public func start() {
        cameraLock.lock()
        defer { cameraLock.unlock() }

        session = AVCaptureSession()
        guard let captureDevice = captureDevice else {
            return
        }
        session.beginConfiguration()
        applyMultitaskingCameraAccess()

        guard let deviceInput = try? AVCaptureDeviceInput(device: captureDevice),
            session.canAddInput(deviceInput) else {
            session.commitConfiguration()
            handleCaptureFailed(reason: .configurationFailure)
            logger.error(msg: "DefaultCameraCaptureSource configuration failure")
            return
        }
        session.addInput(deviceInput)
        updateDeviceCaptureFormat()
        output.setSampleBufferDelegate(self, queue: captureQueue)

        if session.canAddOutput(output) {
            session.addOutput(output)
        } else {
            session.commitConfiguration()
            handleCaptureFailed(reason: .configurationFailure)
            logger.error(msg: "DefaultCameraCaptureSource configuration failure")
            return
        }
        session.commitConfiguration()
        updateOrientation()
        // `session.startRunning()` should be called after `session.commitConfiguration()` is complete.
        // However, occacsionally `commitConfiguration()` runs asynchronously, so when `startRunning()`
        // is called, `commitConfiguration()` is still in progress and the state is still `uncommited`.
        // This can be reproduced by repeatedly switching or toggling the camera using the RN demo.
        // Adding a 100ms delay ensures that `session.commitConfiguration()` is complete before calling
        // `session.startRunning()`.
        Thread.sleep(forTimeInterval: 0.1)
        session.startRunning()

        // If the torch was currently on, starting the sessions
        // would turn it off. See if we can turn it back on.
        let currentTorchEnabled = torchEnabled
        self.torchEnabled = currentTorchEnabled

        ObserverUtils.forEach(observers: captureSourceObservers) { (observer: CaptureSourceObserver) in
            observer.captureDidStart()
        }
    }

    /// Applied to every new session, since `start()` builds a new one each time. Asks the session it
    /// configures, as AVFoundation documents both properties per session.
    private func applyMultitaskingCameraAccess() {
        guard isMultitaskingCameraAccessEnabled else { return }
        if #available(iOS 16.0, *), session.isMultitaskingCameraAccessSupported {
            session.isMultitaskingCameraAccessEnabled = true
        }
    }

    public func stop() {
        cameraLock.lock()
        defer { cameraLock.unlock() }

        session.stopRunning()

        // If the torch was currently on, stopping the sessions
        // would turn it off. See if we can turn it back on.
        let currentTorchEnabled = torchEnabled
        self.torchEnabled = currentTorchEnabled

        ObserverUtils.forEach(observers: captureSourceObservers) { (observer: CaptureSourceObserver) in
            observer.captureDidStop()
        }
    }

    public func switchCamera() {
        let isUsingFrontCamera = device?.type == .videoFrontCamera
        device = MediaDevice.listVideoDevices().first { mediaDevice in
            mediaDevice.type == (isUsingFrontCamera ? .videoBackCamera : .videoFrontCamera)
        }
        
        if device == nil {
            let attributes = [
                EventAttributeName.videoInputError: MediaError.noCameraSelected
            ]
            eventAnalyticsController?.publishEvent(name: .videoInputFailed, attributes: attributes)
            logger.error(msg: "Unable to switch camera. Error: \(MediaError.noCameraSelected.localizedDescription)")
            return
        }
    }

    public func addCaptureSourceObserver(observer: CaptureSourceObserver) {
        captureSourceObservers.add(observer)
    }

    public func removeCaptureSourceObserver(observer: CaptureSourceObserver) {
        captureSourceObservers.remove(observer)
    }

    private func updateOrientation() {
        guard let connection = output.connection(with: AVMediaType.video) else {
            return
        }

        DispatchQueue.main.async {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
            self.orientation = scene?.interfaceOrientation ?? .unknown

            switch self.orientation {
            case .portrait, .unknown:
                connection.videoOrientation = .portrait
            case .portraitUpsideDown:
                connection.videoOrientation = .portraitUpsideDown
            case .landscapeLeft:
                connection.videoOrientation = .landscapeLeft
            case .landscapeRight:
                connection.videoOrientation = .landscapeRight
            @unknown default:
                break
            }
        }
    }

    private func updateDeviceCaptureFormat() {
        guard let captureDevice = captureDevice else {
            return
        }
        // choose a supported format that is closest to `self.format`.
        try? captureDevice.lockForConfiguration()
        let newAVFormat = captureDevice.formats.min { avFormatA, avFormatB in
            let formatA = VideoCaptureFormat.fromAVCaptureDeviceFormat(format: avFormatA)
            let formatB = VideoCaptureFormat.fromAVCaptureDeviceFormat(format: avFormatB)
            return closestFormat(formatA: formatA, formatB: formatB)
        }
        guard let chosenFormat = newAVFormat, chosenFormat != captureDevice.activeFormat else {
            captureDevice.unlockForConfiguration()
            return
        }
        captureDevice.activeFormat = chosenFormat
        captureDevice.unlockForConfiguration()
    }

    func closestFormat(formatA: VideoCaptureFormat, formatB: VideoCaptureFormat) -> Bool {
        let diffA = abs(formatA.width - format.width) + abs(formatA.height - format.height)
        let diffB = abs(formatB.width - format.width) + abs(formatB.height - format.height)
        if diffA == diffB {
            return abs(formatA.maxFrameRate - format.maxFrameRate) < abs(formatB.maxFrameRate - format.maxFrameRate)
        }
        return diffA < diffB
    }
    
    @objc private func deviceOrientationDidChange(notification: NSNotification) {
        captureQueue.async {
            self.updateOrientation()
        }
    }

    private func handleCaptureFailed(reason: CaptureSourceError) {
        eventAnalyticsController?.publishEvent(name: .videoInputFailed, attributes: [
            EventAttributeName.videoInputError: reason
        ])
        
        ObserverUtils.forEach(observers: captureSourceObservers) { (observer: CaptureSourceObserver) in
            observer.captureDidFail(error: reason)
        }
    }

    public func setEventAnalyticsController(eventAnalyticsController: EventAnalyticsController?) {
        self.eventAnalyticsController = eventAnalyticsController
    }
    
    @objc private func handleWasInterrupted(_ notification: Notification) {

        guard let userInfo = notification.userInfo else { return }
        
        var attributes: [AnyHashable: Any] = [:]
        if let reasonValue = userInfo[AVCaptureSessionInterruptionReasonKey] as? NSNumber,
           let reason = AVCaptureSession.InterruptionReason(rawValue: reasonValue.intValue) {
            let interruptionReason = VideoInterruptionReason(from: reason)
            attributes = [
                EventAttributeName.videoInterruptionReason: interruptionReason
            ]
        }
        
        self.eventAnalyticsController?.publishEvent(name: .videoInterruptionBegan,
                                                    attributes: attributes,
                                                    notifyObservers: false)
    }

    @objc private func handleInterruptionEnded(_ notification: Notification) {
        self.eventAnalyticsController?.publishEvent(name: .videoInterruptionEnded,
                                                    attributes: [:],
                                                    notifyObservers: false)
    }
}

extension DefaultCameraCaptureSource: AVCaptureVideoDataOutputSampleBufferDelegate {
    public func captureOutput(_: AVCaptureOutput,
                              didOutput sampleBuffer: CMSampleBuffer,
                              from _: AVCaptureConnection) {
        guard let frame = VideoFrame(sampleBuffer: sampleBuffer) else {
            handleCaptureFailed(reason: .invalidFrame)
            logger.error(msg: "DefaultCameraCaptureSource could not convert captured CMSampleBuffer to video frame")

            return
        }

        sinks.forEach { item in
            guard let sink = item as? VideoSink else { return }
            sink.onVideoFrameReceived(frame: frame)
        }
    }
}
