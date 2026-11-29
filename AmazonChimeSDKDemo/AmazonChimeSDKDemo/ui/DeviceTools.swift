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

// Device-page tools (spec 2.3 / 2.8): live input level, "Test microphone" and "Play test sound".
// They run only before join and release the microphone before `audioVideo.start()`.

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
            recorder.record()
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

/// 440 Hz sine, 0.1 s ramps, 1 s hold, peak gain 0.1 (`devices/TestSound.ts`), as an in-memory WAV.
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
