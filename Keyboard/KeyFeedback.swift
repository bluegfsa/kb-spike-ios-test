import UIKit
import AVFoundation
import AudioToolbox
import CoreHaptics

/// 按键反馈：声音 + 震动。
/// 声音：极简 AVAudioPlayer（每种一个、启动时预加载、音频会话在后台一次性激活），
/// 既跟随系统媒体音量，又不在打字主线程上做重活（避免键盘卡顿）。
final class KeyFeedback {
    static let shared = KeyFeedback()

    private var hapticEngine: CHHapticEngine?

    private var normalPlayer: AVAudioPlayer?
    private var deletePlayer: AVAudioPlayer?
    private let soundVolume: Float = 0.9

    private init() {
        setupHaptics()
        setupSounds()
        // 音频会话在后台线程一次性配置好，主线程绝不做 setActive（避免首次按键卡顿）
        DispatchQueue.global(qos: .utility).async {
            let s = AVAudioSession.sharedInstance()
            try? s.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            try? s.setActive(true)
        }
    }

    deinit {
        hapticEngine?.stop(completionHandler: nil)
        normalPlayer?.stop()
        deletePlayer?.stop()
    }

    // MARK: - 声音

    private func setupSounds() {
        normalPlayer = Self.makePlayer(named: "1_normal")
        deletePlayer = Self.makePlayer(named: "2_delete")
    }

    private static func makePlayer(named name: String) -> AVAudioPlayer? {
        let url = Bundle.main.url(forResource: name, withExtension: "wav")
            ?? Bundle.main.url(forResource: name, withExtension: "wav", subdirectory: "Sounds")
        guard let url, let p = try? AVAudioPlayer(contentsOf: url) else { return nil }
        p.prepareToPlay()
        p.volume = 0.9
        return p
    }

    private func playNormal() {
        guard let p = normalPlayer else { return }
        p.currentTime = 0
        p.volume = soundVolume
        p.play()
    }

    private func playDeleteClip() {
        guard let p = deletePlayer else { playNormal(); return }
        p.currentTime = 0
        p.volume = soundVolume
        p.play()
    }

    private func playSound() {
        guard SettingsStore.shared().keySoundLevel > 0 else { return }
        playNormal()
    }

    private func playDeleteSound() {
        guard SettingsStore.shared().keySoundLevel > 0 else { return }
        playDeleteClip()
    }

    func previewSound() {
        guard SettingsStore.shared().keySoundLevel > 0 else { return }
        playNormal()
    }

    // MARK: - 震动

    private func setupHaptics() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let engine = try CHHapticEngine()
                engine.playsHapticsOnly = true
                engine.stoppedHandler = { [weak self] _ in self?.hapticEngine = nil }
                engine.resetHandler = { [weak self] in try? self?.hapticEngine?.start() }
                try engine.start()
                DispatchQueue.main.async { self?.hapticEngine = engine }
            } catch { }
        }
    }

    func play() { playSound(); playHaptic() }
    func playDelete() { playDeleteSound(); playHaptic() }

    func playHaptic() {
        guard SettingsStore.shared().keyHapticLevel > 0 else { return }
        if let engine = hapticEngine {
            do {
                let intensity = CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.1)
                let sharpness = CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.4)
                let event = CHHapticEvent(eventType: .hapticTransient, parameters: [intensity, sharpness], relativeTime: 0)
                let pattern = try CHHapticPattern(events: [event], parameters: [])
                let player = try engine.makePlayer(with: pattern)
                try player.start(atTime: 0)
                return
            } catch { }
        }
        AudioServicesPlaySystemSound(1519)
    }
}
