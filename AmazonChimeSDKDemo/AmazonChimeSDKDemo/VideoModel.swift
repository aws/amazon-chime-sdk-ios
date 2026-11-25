//
//  VideoModel.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import AmazonChimeSDK
import AVFoundation
import UIKit

/// The local camera pipeline, shared by the device-check preview and the meeting:
/// `DefaultCameraCaptureSource` -> [background blur / replacement processor] -> preview + SDK.
final class VideoModel: NSObject {
    enum CameraProblem: Equatable {
        case accessOff, inUse, notFound, failed
    }

    let camera: DefaultCameraCaptureSource
    private let logger: Logger
    private let cameraQueue = DispatchQueue(label: "com.amazonaws.chime.demo.camera")
    private lazy var blurProcessor = BackgroundBlurVideoFrameProcessor(
        backgroundBlurConfiguration: BackgroundBlurConfiguration(logger: ConsoleLogger(name: "BackgroundBlurProcessor"),
                                                                 blurStrength: .medium))
    private var replacementProcessor: BackgroundReplacementVideoFrameProcessor?
    private var activeProcessor: VideoSource?
    private weak var previewView: DefaultVideoRenderView?
    private weak var sendingFacade: AudioVideoFacade?
    private var sendConfig = LocalVideoConfiguration()

    private(set) var isCameraRunning = false
    private(set) var isSending = false
    private(set) var effect = "none"
    var onProblem: ((CameraProblem?) -> Void)?

    static var backgroundEffectsAvailable: Bool { BackgroundFilterProcessor.isAvailable() }

    init(eventAnalyticsController: EventAnalyticsController, logger: Logger) {
        self.logger = logger
        camera = DefaultCameraCaptureSource(logger: ConsoleLogger(name: "DemoCameraSource"))
        camera.setEventAnalyticsController(eventAnalyticsController: eventAnalyticsController)
        super.init()
        camera.addCaptureSourceObserver(observer: self)
        NotificationCenter.default.addObserver(self, selector: #selector(sessionInterrupted(_:)),
                                               name: .AVCaptureSessionWasInterrupted, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: Devices

    var cameras: [MediaDevice] { MediaDevice.listVideoDevices() }
    var currentCamera: MediaDevice? { camera.device }
    var isFrontCamera: Bool { camera.device?.type == .videoFrontCamera }

    func selectCamera(_ device: MediaDevice) {
        cameraQueue.async { self.camera.device = device } // restarts the session if running
        DispatchQueue.main.async { self.updatePreviewMirror() }
    }

    static func label(of device: MediaDevice) -> String {
        switch device.type {
        case .videoFrontCamera: return Str.frontCamera
        case .videoBackCamera: return Str.backCamera
        default: return device.label
        }
    }

    // MARK: Camera on / off

    /// Starts the camera after checking permission; `completion(false)` on denial or no camera.
    func startCamera(completion: ((Bool) -> Void)? = nil) {
        guard camera.device != nil || !cameras.isEmpty else {
            onProblem?(.notFound)
            completion?(false)
            return
        }
        Permissions.requestCamera { granted in
            guard granted else {
                self.onProblem?(.accessOff)
                completion?(false)
                return
            }
            self.isCameraRunning = true
            self.onProblem?(nil)
            self.cameraQueue.async {
                self.camera.start()
                DispatchQueue.main.async { completion?(true) }
            }
        }
    }

    func stopCamera() {
        isCameraRunning = false
        cameraQueue.async { self.camera.stop() }
    }

    // MARK: Preview

    func attachPreview(_ view: DefaultVideoRenderView?) {
        if let old = previewView {
            outputSource.removeVideoSink(sink: old)
            old.resetImage()
        }
        previewView = view
        if let view = view {
            outputSource.addVideoSink(sink: view)
        }
        updatePreviewMirror()
    }

    /// Mirrors the front camera unless "Mirror my video" is off (the SDK sends unmirrored video).
    var mirrorSelfView = true {
        didSet { updatePreviewMirror() }
    }

    private func updatePreviewMirror() {
        previewView?.mirror = isFrontCamera && mirrorSelfView
    }

    // MARK: Background effects

    /// The source the preview and the SDK read: the processor when an effect is on, else the camera.
    var outputSource: VideoSource { activeProcessor ?? camera }

    /// Applies `backgroundEffect` none / blur / color / image. Returns false when the effect cannot run
    /// (no ML framework); the caller resets the option and shows `Str.backgroundUnavailable`.
    @discardableResult
    func applyBackground(effect newEffect: String, blurStrength: String, colorHex: String) -> Bool {
        if newEffect != "none" && !VideoModel.backgroundEffectsAvailable {
            setProcessor(nil)
            effect = "none"
            return false
        }
        effect = newEffect
        switch newEffect {
        case "blur":
            blurProcessor.setBlurStrength(newBlurStrength: Self.blurStrength(blurStrength))
            setProcessor(blurProcessor)
        case "color", "image":
            let image = newEffect == "image" ? beachImage() : colorImage(colorHex)
            if let processor = replacementProcessor {
                processor.setBackgroundImage(newBackgroundReplacementImage: image)
            } else {
                replacementProcessor = BackgroundReplacementVideoFrameProcessor(
                    backgroundReplacementConfiguration: BackgroundReplacementConfiguration(
                        logger: ConsoleLogger(name: "BackgroundReplacementProcessor"),
                        backgroundReplacementImage: image))
            }
            setProcessor(replacementProcessor)
        default:
            setProcessor(nil)
        }
        return true
    }

    static func blurStrength(_ value: String) -> BackgroundBlurStrength {
        switch value {
        case "low": return .low
        case "high": return .high
        default: return .medium
        }
    }

    private func setProcessor(_ processor: VideoSource?) {
        let oldOutput = outputSource
        if let preview = previewView {
            oldOutput.removeVideoSink(sink: preview)
        }
        if let old = activeProcessor as? VideoSink {
            camera.removeVideoSink(sink: old)
        }
        activeProcessor = processor
        if let sink = processor as? VideoSink {
            camera.addVideoSink(sink: sink)
        }
        if let preview = previewView {
            outputSource.addVideoSink(sink: preview)
        }
        if isSending, let facade = sendingFacade {
            facade.startLocalVideo(source: outputSource, config: sendConfig)
        }
    }

    /// The replacement processor does not scale its image, so it is drawn at the frame size, upright for
    /// the current interface orientation (camera buffers follow it, `DefaultCameraCaptureSource.updateOrientation`).
    private func frameSize() -> CGSize {
        let format = camera.format
        let long = CGFloat(max(format.width, format.height))
        let short = CGFloat(min(format.width, format.height))
        let landscape = UIApplication.shared.windows.first?.windowScene?.interfaceOrientation.isLandscape ?? false
        return landscape ? CGSize(width: long, height: short) : CGSize(width: short, height: long)
    }

    private func renderer(_ size: CGSize) -> UIGraphicsImageRenderer {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format)
    }

    private func colorImage(_ hex: String) -> UIImage {
        let size = frameSize()
        let color = UIColor(hexString: hex) ?? UIColor(hex: 0x1D4ED8)
        return renderer(size).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    /// The JS demo's beach sample (`Assets.xcassets/beach`), cover-cropped to the frame.
    private func beachImage() -> UIImage {
        let size = frameSize()
        guard let beach = UIImage(named: "beach") else { return colorImage("#1d4ed8") }
        let scale = max(size.width / beach.size.width, size.height / beach.size.height)
        let drawn = CGSize(width: beach.size.width * scale, height: beach.size.height * scale)
        let origin = CGPoint(x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2)
        return renderer(size).image { _ in
            beach.draw(in: CGRect(origin: origin, size: drawn))
        }
    }

    // MARK: Sending

    func startSending(_ facade: AudioVideoFacade, maxBitRateKbps: UInt32 = 0) {
        sendingFacade = facade
        sendConfig = LocalVideoConfiguration(maxBitRateKbps: maxBitRateKbps)
        isSending = true
        facade.startLocalVideo(source: outputSource, config: sendConfig)
    }

    func stopSending() {
        isSending = false
        sendingFacade?.stopLocalVideo()
    }

    func switchCamera() {
        cameraQueue.async { self.camera.switchCamera() }
        DispatchQueue.main.async { self.updatePreviewMirror() }
    }

    /// Tears the pipeline down when the meeting ends.
    func teardown() {
        if isSending { stopSending() }
        attachPreview(nil)
        setProcessor(nil)
        stopCamera()
        camera.torchEnabled = false
    }

    @objc private func sessionInterrupted(_ notification: Notification) {
        guard isCameraRunning,
              let raw = notification.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int,
              let reason = AVCaptureSession.InterruptionReason(rawValue: raw) else {
            return
        }
        if reason == .videoDeviceInUseByAnotherClient {
            DispatchQueue.main.async { self.onProblem?(.inUse) }
        }
    }
}

extension VideoModel: CaptureSourceObserver {
    func captureDidStart() {
        logger.info(msg: "[DEMO] Camera started")
    }

    func captureDidStop() {
        logger.info(msg: "[DEMO] Camera stopped")
    }

    func captureDidFail(error: CaptureSourceError) {
        logger.error(msg: "[DEMO] Camera failed: \(error.description)")
        DispatchQueue.main.async {
            self.isCameraRunning = false
            self.onProblem?(.failed)
        }
    }
}

/// Microphone / camera permission helpers.
enum Permissions {
    static var micStatus: AVAudioSession.RecordPermission { AVAudioSession.sharedInstance().recordPermission }
    static var cameraStatus: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .video) }
    static var micDenied: Bool { micStatus == .denied }
    static var cameraDenied: Bool { cameraStatus == .denied || cameraStatus == .restricted }
    static var needsPrompt: Bool { micStatus == .undetermined || cameraStatus == .notDetermined }

    static func requestMic(_ completion: @escaping (Bool) -> Void) {
        switch micStatus {
        case .granted: completion(true)
        case .denied: completion(false)
        default:
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                DispatchQueue.main.async { completion(granted) }
            }
        }
    }

    static func requestCamera(_ completion: @escaping (Bool) -> Void) {
        switch cameraStatus {
        case .authorized: completion(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async { completion(granted) }
            }
        default: completion(false)
        }
    }

    /// Asks for whichever is undetermined, microphone first.
    static func requestBoth(_ completion: @escaping () -> Void) {
        requestMic { _ in requestCamera { _ in completion() } }
    }

    static func openAppSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}
