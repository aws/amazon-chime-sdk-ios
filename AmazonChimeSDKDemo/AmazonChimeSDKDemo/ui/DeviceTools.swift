//
//  DeviceTools.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import AmazonChimeSDK
import AVFoundation
import UIKit

// Device tools: live input level, "Test microphone" and "Play test sound". The level and the microphone
// test run only before join and release the microphone before `audioVideo.start()`; the test sound is
// also offered in the meeting.

/// Input level from `AVAudioRecorder` metering (recording to a throwaway file).
final class MicLevelMeter {
    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    var onLevel: ((Double) -> Void)?

    func start() {
        guard recorder == nil, Permissions.micStatus == .granted else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("level-meter.caf")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatAppleIMA4,
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
        ]
        do {
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder.isMeteringEnabled = true
            guard recorder.record() else { return }
            self.recorder = recorder
        } catch {
            return
        }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            guard let recorder = self?.recorder else { return }
            recorder.updateMeters()
            self?.onLevel?(MeetingClock.levelPercent(peakDb: Double(recorder.peakPower(forChannel: 0))))
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        recorder?.stop()
        recorder?.deleteRecording()
        recorder = nil
    }
}

/// Records 3 s, counts down "Recording, plays back in N s", then plays it back ("Playing").
final class MicTester: NSObject, AVAudioPlayerDelegate {
    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?
    private var countdown: Timer?
    private(set) var isRunning = false
    private var secondsLeft = 3
    var onLabel: ((String?) -> Void)?
    var onFailure: ((String) -> Void)?

    func start() {
        guard !isRunning else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mic-test.m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 1,
        ]
        do {
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            guard recorder.record(forDuration: 3) else {
                onFailure?(Str.micTestFailed(Str.micTestRecordingFailed))
                return
            }
            self.recorder = recorder
        } catch {
            onFailure?(Str.micTestFailed(error.localizedDescription))
            return
        }
        isRunning = true
        secondsLeft = 3
        onLabel?(Str.micTestRecording(secondsLeft))
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] timer in
            guard let self = self else {
                timer.invalidate()
                return
            }
            self.secondsLeft -= 1
            if self.secondsLeft > 0 {
                self.onLabel?(Str.micTestRecording(self.secondsLeft))
            } else {
                timer.invalidate()
                self.playBack(url)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        countdown = timer
    }

    private func playBack(_ url: URL) {
        recorder?.stop()
        recorder = nil
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = self
            player.play()
            self.player = player
            onLabel?(Str.playing)
        } catch {
            finish()
            onFailure?(Str.micTestFailed(error.localizedDescription))
        }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        finish()
    }

    func cancel() {
        recorder?.stop()
        player?.stop()
        finish()
    }

    private func finish() {
        countdown?.invalidate()
        countdown = nil
        recorder = nil
        player = nil
        isRunning = false
        onLabel?(nil)
    }
}

/// 440 Hz sine, 0.1 s ramps, 1 s hold, peak gain 0.1, as an in-memory WAV.
final class TestTone {
    static let playMs = 1300
    private var player: AVAudioPlayer?

    func play() {
        player = try? AVAudioPlayer(data: TestTone.wav())
        player?.play()
    }

    func stop() {
        player?.stop()
        player = nil
    }

    static func wav(sampleRate: Int = 44100) -> Data {
        let ramp = 0.1, hold = 1.0
        let count = Int(Double(sampleRate) * (ramp * 2 + hold))
        var samples = [Int16](repeating: 0, count: count)
        for i in 0 ..< count {
            let t = Double(i) / Double(sampleRate)
            let envelope = t < ramp ? t / ramp : (t > ramp + hold ? max(0, (ramp * 2 + hold - t) / ramp) : 1)
            samples[i] = Int16(sin(2 * Double.pi * 440 * t) * 0.1 * envelope * Double(Int16.max))
        }
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        let byteCount = count * 2
        data.append(contentsOf: Array("RIFF".utf8))
        append(UInt32(36 + byteCount))
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(UInt32(sampleRate))
        append(UInt32(sampleRate * 2))
        append(UInt16(2))
        append(UInt16(16))
        data.append(contentsOf: Array("data".utf8))
        append(UInt32(byteCount))
        for sample in samples { append(sample) }
        return data
    }
}

/// The speaker and camera lists of the device page and the meeting; each caller adds its own rows.
enum DeviceMenu {
    static func speakers(_ model: MeetingModel, chosen: @escaping () -> Void) -> [SheetItem] {
        let current = model.selectedAudioDevice?.label ?? model.activeAudioDevice?.label
        let items = model.audioDevices.map { device -> SheetItem in
            SheetItem.action(SheetAction(device.label, checked: device.label == current) { [weak model] in
                model?.chooseAudioDevice(device)
                chosen()
            })
        }
        return items.isEmpty ? [.note(Str.deviceSelectionUnavailable)] : items
    }

    static func cameras(_ videoModel: VideoModel, chosen: @escaping (MediaDevice) -> Void) -> [SheetItem] {
        let current = videoModel.currentCamera
        let items = videoModel.cameras.map { device -> SheetItem in
            SheetItem.action(SheetAction(VideoModel.label(of: device), checked: device.type == current?.type) { [weak videoModel] in
                videoModel?.selectCamera(device)
                chosen(device)
            })
        }
        return items.isEmpty ? [.note(Str.deviceSelectionUnavailable)] : items
    }
}

/// The live input level, 0-100: a recorder before join; during the meeting your own level as the
/// meeting reports it (the meeting holds the microphone then).
final class InputLevel {
    private let meter = MicLevelMeter()
    private weak var model: MeetingModel?
    private let fromMeeting: Bool
    private var timer: Timer?

    init(model: MeetingModel, fromMeeting: Bool) {
        self.model = model
        self.fromMeeting = fromMeeting
    }

    func start(_ onLevel: @escaping (Double) -> Void) {
        stop()
        guard fromMeeting else {
            meter.onLevel = onLevel
            meter.start()
            return
        }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let model = self?.model else { return }
            let level = model.isMuted ? 0 : (model.roster[model.localAttendeeId]?.level ?? 0)
            onLevel(level * 100)
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        meter.stop()
        timer?.invalidate()
        timer = nil
    }
}

/// The Microphone, Speaker, Camera and Resolution pickers with their sheets, shared by the device page
/// and Settings. Before join the microphone sheet shows the input level and Test microphone; in the
/// meeting it leaves the test out.
final class DevicePickers {
    let microphone = SelectButton(icon: Icon.mic(16))
    let speaker = SelectButton(icon: Icon.volume(16))
    let camera = SelectButton(icon: Icon.video(16))
    let resolution = SelectButton(icon: Icon.focus(16))
    let level: InputLevel
    /// Sheets are presented from here.
    weak var presenter: UIViewController?
    /// A microphone test ended (Settings restarts its inline level).
    var onMicTestFinished: (() -> Void)?
    /// A row the Audio devices option leaves out was tapped (the device page opens Settings > Audio).
    var onNotUsed: (() -> Void)?
    private weak var model: MeetingModel?
    private let config: DemoConfig
    private let inMeeting: Bool
    private let levelInSheet: Bool
    private let micTester = MicTester()
    private let testTone = TestTone()

    /// `levelInSheet`: the microphone sheet has its own level row (Settings shows the level inline).
    init(model: MeetingModel, config: DemoConfig, inMeeting: Bool, levelInSheet: Bool) {
        self.model = model
        self.config = config
        self.inMeeting = inMeeting
        self.levelInSheet = levelInSheet
        level = InputLevel(model: model, fromMeeting: inMeeting)
        microphone.addAction(UIAction { [weak self] _ in self?.openMicrophoneMenu() }, for: .touchUpInside)
        speaker.addAction(UIAction { [weak self] _ in self?.openSpeakerMenu() }, for: .touchUpInside)
        camera.addAction(UIAction { [weak self] _ in self?.openCameraMenu() }, for: .touchUpInside)
        resolution.addAction(UIAction { [weak self] _ in self?.openResolutionMenu() }, for: .touchUpInside)
        refresh()
    }

    private var micAllowed: Bool {
        Permissions.micStatus == .granted && !(model?.listenOnly ?? false)
    }

    func refresh() {
        guard let model = model else { return }
        let active = model.activeAudioDevice
        let input = AVAudioSession.sharedInstance().currentRoute.inputs.first?.portName
        let audioDevices = model.audioDevicesOption
        let notUsed = Str.notUsedByAudioDevices(audioDevices.label)
        let micValue = micAllowed ? (input ?? active?.label ?? Str.deviceSelectionUnavailable) : Str.microphoneBlockedLabel
        microphone.setValue(audioDevices.microphone ? micValue : notUsed, accessibilityName: Str.microphone)
        speaker.setValue(audioDevices.speaker ? (model.selectedAudioDevice?.label ?? active?.label ?? Str.deviceSelectionUnavailable)
                                              : notUsed, accessibilityName: Str.speaker)
        let current = model.videoModel.currentCamera
        camera.setValue(current.map { VideoModel.label(of: $0) } ?? Str.deviceSelectionUnavailable, accessibilityName: Str.camera)
        camera.isEnabled = !model.videoDisabled
        let format = model.videoModel.captureFormat
        resolution.setValue(Str.resolutionValue(format.width, format.height), accessibilityName: Str.resolution)
        resolution.isEnabled = !model.videoDisabled
    }

    /// Stops the level, a running microphone test and the test tone.
    func stop() {
        level.stop()
        micTester.cancel()
        testTone.stop()
    }

    private func present(_ title: String, _ items: [SheetItem], onClose: (() -> Void)? = nil) {
        guard let presenter = presenter else { return }
        SheetViewController.present(from: presenter, title: title, items: items, onClose: onClose)
    }

    private func openMicrophoneMenu() {
        guard model?.audioDevicesOption.microphone ?? true else {
            onNotUsed?()
            return
        }
        micTester.onLabel = nil
        var items: [SheetItem] = [
            .note(Str.microphoneRouteNote),
            SheetItem.action(SheetAction(Str.noiseSuppression, detail: Str.noiseSuppressionDescription, icon: Icon.audioLines(),
                                         checked: config.bool(.noiseSuppression), keepOpen: true) { [weak self] in
                guard let self = self else { return }
                self.config.set(.noiseSuppression, bool: !self.config.bool(.noiseSuppression))
            }),
            .separator,
        ]
        guard micAllowed else {
            items.append(.note(Str.accessOff(Str.microphone)))
            present(Str.microphone, items) { [weak self] in self?.refresh() }
            return
        }
        var restartSheetLevel: (() -> Void)?
        if levelInSheet {
            let levelRow = UIStackView()
            let levelIcon = UIImageView(image: Icon.audioLines()?.withRenderingMode(.alwaysTemplate))
            levelIcon.tintColor = Palette.textMuted
            let bar = LevelBar()
            levelRow.addArrangedSubview(levelIcon)
            levelRow.addArrangedSubview(bar)
            levelRow.spacing = 10
            levelRow.alignment = .center
            levelRow.isLayoutMarginsRelativeArrangement = true
            levelRow.layoutMargins = UIEdgeInsets(top: 12, left: 10, bottom: 12, right: 10)
            levelRow.isAccessibilityElement = true
            levelRow.accessibilityLabel = Str.inputLevel
            let showLevel: (Double) -> Void = { [weak bar] percent in bar?.setLevel(percent: percent) }
            level.start(showLevel)
            items.append(.custom(levelRow))
            restartSheetLevel = { [weak self, weak levelRow] in
                if levelRow?.window != nil { self?.level.start(showLevel) }
            }
        }
        if !inMeeting {
            let test = SheetRow(action: SheetAction(micTester.isRunning ? Str.playing : Str.testMicrophone,
                                                    detail: Str.testMicrophoneDescription, icon: Icon.circleDot(),
                                                    enabled: !micTester.isRunning, handler: {})) { [weak self] _ in
                self?.level.stop()
                self?.micTester.start()
            }
            micTester.onLabel = { [weak self, weak test] label in
                test?.setTitle(label ?? Str.testMicrophone, enabled: label == nil)
                guard label == nil else { return }
                restartSheetLevel?()
                self?.onMicTestFinished?()
            }
            micTester.onFailure = { message in ToastCenter.shared.show(message) }
            items.append(.custom(test))
        }
        present(Str.microphone, items) { [weak self] in
            guard let self = self else { return }
            if self.levelInSheet { self.level.stop() }
            self.micTester.cancel()
            self.refresh()
        }
    }

    private func openSpeakerMenu() {
        guard let model = model else { return }
        guard model.audioDevicesOption.speaker else {
            onNotUsed?()
            return
        }
        var items = DeviceMenu.speakers(model) { [weak self] in self?.refresh() }
        items.append(.separator)
        let tone = SheetRow(action: SheetAction(Str.playTestSound, detail: Str.playTestSoundDescription, icon: Icon.play(),
                                                handler: {})) { [weak self] row in
            self?.testTone.play()
            row.setTitle(Str.playing, enabled: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(TestTone.playMs)) { [weak row] in
                row?.setTitle(Str.playTestSound, enabled: true)
            }
        }
        items.append(.custom(tone))
        present(Str.speaker, items) { [weak self] in self?.refresh() }
    }

    private func openCameraMenu() {
        guard let model = model else { return }
        let items = DeviceMenu.cameras(model.videoModel) { [weak self] device in
            self?.config.remember(VideoModel.rememberedCameraKey, device.type.description)
            self?.refresh()
        }
        present(Str.camera, items)
    }

    private func openResolutionMenu() {
        guard let model = model else { return }
        let video = model.videoModel
        let current = video.captureFormat
        let limit = model.audioVideoConfig.videoMaxResolution
        let formats = video.captureFormats(maxWidth: limit.width, maxHeight: limit.height)
        let items: [SheetItem] = formats.isEmpty ? [.note(Str.deviceSelectionUnavailable)] : formats.map { format in
            SheetItem.action(SheetAction(Str.resolutionValue(format.width, format.height),
                                         checked: format.width == current.width && format.height == current.height) { [weak self, weak video] in
                video?.selectFormat(format)
                self?.refresh()
            })
        }
        present(Str.resolution, items)
    }
}
