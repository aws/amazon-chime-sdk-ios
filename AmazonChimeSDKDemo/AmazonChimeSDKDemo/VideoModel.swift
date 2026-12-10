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

        var message: String {
            switch self {
            case .accessOff: return Str.accessOff(Str.camera)
            case .inUse: return Str.cameraInUse
            case .notFound: return Str.cameraNotFound
            case .failed: return Str.cameraFailed
            }
        }
    }

    let camera: DefaultCameraCaptureSource
    private let logger: Logger
    private let cameraQueue = DispatchQueue(label: "com.amazonaws.chime.demo.camera")
    private lazy var blurProcessor = BackgroundBlurVideoFrameProcessor(
        backgroundBlurConfiguration: BackgroundBlurConfiguration(logger: ConsoleLogger(name: "BackgroundBlurProcessor"),
                                                                 blurStrength: .medium))
    private var replacementProcessor: BackgroundReplacementVideoFrameProcessor?
    /// The camera frames' size as last seen, and the size the replacement image was drawn for.
    private let frameSizes = FrameSizeWatcher()
    private var cameraFrameSize: CGSize?
    private var replacementSize = CGSize.zero
    private var replacementColor = ""
    private var uploadedImage: UIImage?
    private var activeProcessor: VideoSource?
    private weak var previewView: DefaultVideoRenderView?
    private weak var sendingFacade: AudioVideoFacade?
    private var sendConfig = LocalVideoConfiguration()

    private(set) var isCameraRunning = false
    private(set) var isSending = false
    private(set) var effect = "none"
    var onProblem: ((CameraProblem?) -> Void)?

    static var backgroundEffectsAvailable: Bool { BackgroundFilterProcessor.isAvailable() }
    /// `DemoConfig.remember` key of the chosen camera.
    static let rememberedCameraKey = "device.videoInput"

    init(eventAnalyticsController: EventAnalyticsController, logger: Logger) {
        self.logger = logger
        camera = DefaultCameraCaptureSource(logger: ConsoleLogger(name: "DemoCameraSource"))
        camera.setEventAnalyticsController(eventAnalyticsController: eventAnalyticsController)
        currentCamera = camera.device
        captureFormat = camera.format
        super.init()
        // Keeps your video going in picture in picture where the device and app support it.
        camera.isMultitaskingCameraAccessEnabled = true
        camera.addCaptureSourceObserver(observer: self)
        frameSizes.onChange = { [weak self] size in self?.cameraFrameSizeChanged(size) }
        camera.addVideoSink(sink: frameSizes)
        NotificationCenter.default.addObserver(self, selector: #selector(sessionInterrupted(_:)),
                                               name: .AVCaptureSessionWasInterrupted, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: Devices

    var cameras: [MediaDevice] { MediaDevice.listVideoDevices() }
    /// The camera keeps running while the app is in picture in picture (iOS 16 and later, where supported).
    var keepsRunningInPictureInPicture: Bool { camera.isMultitaskingCameraAccessSupported }
    /// The chosen camera, kept on the main thread: the camera source takes it later, on `cameraQueue`.
    private(set) var currentCamera: MediaDevice?
    var isFrontCamera: Bool { currentCamera?.type == .videoFrontCamera }

    func selectCamera(_ device: MediaDevice) {
        currentCamera = device
        updatePreviewMirror()
        cameraQueue.async { self.camera.device = device } // restarts the session if running
    }

    /// The chosen capture format, kept on the main thread like `currentCamera`.
    private(set) var captureFormat: VideoCaptureFormat

    /// The current camera's capture sizes up to the meeting's maximum, one per size, largest first, at
    /// the current frame rate or lower.
    func captureFormats(maxWidth: Int, maxHeight: Int) -> [VideoCaptureFormat] {
        guard let device = currentCamera ?? cameras.first else { return [] }
        let frameRate = captureFormat.maxFrameRate
        var seen = Set<String>()
        return MediaDevice.listSupportedVideoCaptureFormats(mediaDevice: device)
            .filter { max($0.width, $0.height) <= max(maxWidth, maxHeight) && min($0.width, $0.height) <= min(maxWidth, maxHeight) }
            .sorted { $0.width * $0.height > $1.width * $1.height }
            .filter { seen.insert("\($0.width)x\($0.height)").inserted }
            .map { VideoCaptureFormat(width: $0.width, height: $0.height, maxFrameRate: min($0.maxFrameRate, frameRate)) }
    }

    /// Restarts a running camera at the new size.
    func selectFormat(_ format: VideoCaptureFormat) {
        captureFormat = format
        cameraQueue.async { self.camera.format = format }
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
        guard currentCamera != nil || !cameras.isEmpty else {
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

    /// Applies `backgroundEffect` none / blur / color / image (`upload`: your image, nil for the beach sample).
    /// Returns false when the effect cannot run (no ML framework); the caller resets the option and shows
    /// `Str.backgroundUnavailable`.
    @discardableResult
    func applyBackground(effect newEffect: String, blurStrength: String, colorHex: String, upload: UIImage?) -> Bool {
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
            replacementColor = colorHex
            uploadedImage = upload
            let image = replacementImage(size: cameraFrameSize ?? frameSize())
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

    /// The replacement processor does not scale its image, so it is drawn at the camera frames' size and
    /// drawn again when that changes: rotation (camera buffers follow the interface orientation,
    /// `DefaultCameraCaptureSource.updateOrientation`), another resolution or another camera.
    private func cameraFrameSizeChanged(_ size: CGSize) {
        cameraFrameSize = size
        guard effect == "color" || effect == "image", size != replacementSize, let processor = replacementProcessor else {
            return
        }
        logger.info(msg: "[DEMO] Camera frames are now \(Int(size.width))x\(Int(size.height)): redrawing the background")
        processor.setBackgroundImage(newBackgroundReplacementImage: replacementImage(size: size))
    }

    private func replacementImage(size: CGSize) -> UIImage {
        replacementSize = size
        return effect == "image" ? pictureImage(size) : colorImage(replacementColor, size)
    }

    /// Before the first frame: the capture format, upright for the current interface orientation.
    private func frameSize() -> CGSize {
        let format = captureFormat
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

    private func colorImage(_ hex: String, _ size: CGSize) -> UIImage {
        let color = UIColor(hexString: hex) ?? UIColor(hex: 0x1D4ED8)
        return renderer(size).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    /// The uploaded image, else the beach sample (`Assets.xcassets/beach`), cover-cropped to the frame.
    private func pictureImage(_ size: CGSize) -> UIImage {
        guard let picture = uploadedImage ?? UIImage(named: "beach") else { return colorImage("#1d4ed8", size) }
        let scale = max(size.width / picture.size.width, size.height / picture.size.height)
        let drawn = CGSize(width: picture.size.width * scale, height: picture.size.height * scale)
        let origin = CGPoint(x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2)
        return renderer(size).image { _ in
            picture.draw(in: CGRect(origin: origin, size: drawn))
        }
    }

    // MARK: Sending

    /// Your video's maximum bitrate (Video configuration; 0 is the SDK default), applied at once while sending.
    var maxBitRateKbps: UInt32 = 0 {
        didSet {
            guard maxBitRateKbps != oldValue, isSending, let facade = sendingFacade else { return }
            startSending(facade)
        }
    }

    func startSending(_ facade: AudioVideoFacade) {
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
        let other: MediaDeviceType = isFrontCamera ? .videoBackCamera : .videoFrontCamera
        guard let device = cameras.first(where: { $0.type == other }) else { return }
        selectCamera(device)
    }

    /// Tears the pipeline down when the meeting ends.
    func teardown() {
        if isSending { stopSending() }
        attachPreview(nil)
        setProcessor(nil)
        stopCamera()
        camera.torchEnabled = false
        camera.removeVideoSink(sink: frameSizes)
        camera.removeCaptureSourceObserver(observer: self)
    }

    @objc private func sessionInterrupted(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int,
              AVCaptureSession.InterruptionReason(rawValue: raw) == .videoDeviceInUseByAnotherClient else {
            return
        }
        // Posted on the capture session's queue; `isCameraRunning` belongs to the main thread.
        DispatchQueue.main.async {
            if self.isCameraRunning { self.onProblem?(.inUse) }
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

/// Reports the camera frames' size on the main thread whenever it changes.
final class FrameSizeWatcher: NSObject, VideoSink {
    var onChange: ((CGSize) -> Void)?
    /// Touched only on the camera's capture thread.
    private var lastSize = CGSize.zero

    func onVideoFrameReceived(frame: VideoFrame) {
        let size = CGSize(width: frame.width, height: frame.height)
        guard size != lastSize else { return }
        lastSize = size
        DispatchQueue.main.async { [weak self] in self?.onChange?(size) }
    }
}

/// Microphone / camera permission helpers.
enum Permissions {
    static var micStatus: AVAudioSession.RecordPermission { AVAudioSession.sharedInstance().recordPermission }
    static var cameraStatus: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .video) }
    static var micDenied: Bool { micStatus == .denied }
    static var cameraDenied: Bool { cameraStatus == .denied || cameraStatus == .restricted }
    static func needsPrompt(microphone: Bool) -> Bool {
        (microphone && micStatus == .undetermined) || cameraStatus == .notDetermined
    }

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

    /// Asks for whichever is undetermined, microphone first (`microphone` false: the camera only).
    static func requestBoth(microphone: Bool, _ completion: @escaping () -> Void) {
        if microphone {
            requestMic { _ in requestCamera { _ in completion() } }
        } else {
            requestCamera { _ in completion() }
        }
    }

    static func openAppSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}
