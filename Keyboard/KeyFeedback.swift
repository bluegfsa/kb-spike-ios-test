import UIKit
import AudioToolbox
import CoreHaptics

/// 按键反馈：**声音 + 震动**（各带独立开关，均存 config.json）。
/// · 震动：优先 CoreHaptics 瞬态（intensity 0.1 / sharpness 0.4，轻）；失败兜底 `AudioServicesPlaySystemSound(1519)`。
/// · 声音：播放随包自研键音 `1_normal.wav`（普通键）/`2_delete.wav`（删除键），由 `tools/gen_keysounds.py`
///   程序化合成、原创免版权（非常接近 iOS/微信键音但并非同一素材，规避侵权）。用 `AudioServicesPlaySystemSound`
///   播放自定义音，随静音键静音、无需管理 AVAudioSession，适合键盘短促键音。
/// · 开关门控：`SettingsStore.shared().keyHapticLevel` / `.keySoundLevel`（>0 开）。engine 后台起，绝不阻塞主线程。
final class KeyFeedback {
    static let shared = KeyFeedback()

    private var hapticEngine: CHHapticEngine?
    /// 自定义键音 systemSoundID（0＝未加载/加载失败，播放时跳过声音）。
    private var normalSoundID: SystemSoundID = 0
    private var deleteSoundID: SystemSoundID = 0

    private init() {
        setupHaptics()
        setupSounds()
    }

    deinit {
        hapticEngine?.stop(completionHandler: nil)
        if normalSoundID != 0 { AudioServicesDisposeSystemSoundID(normalSoundID) }
        if deleteSoundID != 0 { AudioServicesDisposeSystemSoundID(deleteSoundID) }
    }

    // MARK: - 声音（自研键音，随静音键静音）

    /// 预载随包键音为 systemSoundID。wav 可能被打到 bundle 根（XcodeGen group）或在 Sounds/ 子目录，两处都找。
    private func setupSounds() {
        normalSoundID = Self.loadSound(named: "1_normal")
        deleteSoundID = Self.loadSound(named: "2_delete")
    }

    private static func loadSound(named name: String) -> SystemSoundID {
        let url = Bundle.main.url(forResource: name, withExtension: "wav")
            ?? Bundle.main.url(forResource: name, withExtension: "wav", subdirectory: "Sounds")
        guard let url else { return 0 }
        var id: SystemSoundID = 0
        if AudioServicesCreateSystemSoundID(url as CFURL, &id) == kAudioServicesNoError {
            return id
        }
        return 0
    }

    /// 播放普通键音：随包自研键音，AudioServices 直接播（不依赖系统"键盘反馈"开关，只要手机非静音就响）。
    private func playSound() {
        guard SettingsStore.shared().keySoundLevel > 0 else { return }
        if normalSoundID != 0 { AudioServicesPlaySystemSound(normalSoundID) }
    }

    /// 删除键音：随包删除音；缺失则退回普通键音。
    private func playDeleteSound() {
        guard SettingsStore.shared().keySoundLevel > 0 else { return }
        if deleteSoundID != 0 { AudioServicesPlaySystemSound(deleteSoundID) }
        else if normalSoundID != 0 { AudioServicesPlaySystemSound(normalSoundID) }
    }

    /// 设置面板试听：只出普通键音（不动震动），供打开声音开关时给用户即时反馈。
    func previewSound() {
        guard SettingsStore.shared().keySoundLevel > 0 else { return }
        if normalSoundID != 0 { AudioServicesPlaySystemSound(normalSoundID) }
    }

    // MARK: - 震动

    /// 后台建 CoreHaptics 引擎（不阻塞主线程；失败静默，playHaptic 自动兜底 1519）。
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
            } catch {
                // 保持 nil → playHaptic 走 1519 兜底
            }
        }
    }

    /// 普通键反馈：声音 + 震动（各自受开关门控）。
    func play() { playSound(); playHaptic() }

    /// 删除键反馈（含长按连发）：删除音 + 震动。
    func playDelete() { playDeleteSound(); playHaptic() }

    /// 只震动：开＝CoreHaptics 瞬态(0.1/0.4，更轻)；失败兜底 1519（本机能震）。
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
            } catch {
                // 落到下面的 1519 兜底
            }
        }
        AudioServicesPlaySystemSound(1519) // 兜底：本机验证能震；正式版移除私有 ID
    }
}
