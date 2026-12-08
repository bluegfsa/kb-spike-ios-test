import UIKit
import AudioToolbox
import CoreHaptics

/// 按键反馈：声音 + 震动。
/// 声音：使用 iOS 原生键盘点击音 `UIDevice.playInputClick()`（系统输入音）——
/// 跨 App 音量一致、只跟系统"按键音/铃声"音量、不随媒体音量忽大忽小、随静音键静音、极轻不卡。
/// （自定义 wav 在键盘扩展里会被并入当前媒体会话、跟着媒体音量走，无法保证一致，故弃用。）
/// 需在系统"设置 > 声音与触感 > 键盘反馈 > 按键音"开启；本扩展已实现 UIInputViewAudioFeedback。
final class KeyFeedback {
    static let shared = KeyFeedback()

    private var hapticEngine: CHHapticEngine?

    private init() {
        setupHaptics()
    }

    deinit {
        hapticEngine?.stop(completionHandler: nil)
    }

    // MARK: - 声音（原生键盘点击音）

    private func playClick() {
        guard SettingsStore.shared().keySoundLevel > 0 else { return }
        UIDevice.current.playInputClick()
    }

    /// 设置面板试听：只出普通键音（不动震动）。
    func previewSound() {
        guard SettingsStore.shared().keySoundLevel > 0 else { return }
        UIDevice.current.playInputClick()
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

    /// 普通键反馈：声音 + 震动（各自受开关门控）。
    func play() { playClick(); playHaptic() }

    /// 删除键反馈：系统只有一种点击音，删除也用同一原生点击音。
    func playDelete() { playClick(); playHaptic() }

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
