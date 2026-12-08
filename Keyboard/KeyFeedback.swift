import UIKit
import AVFoundation
import AudioToolbox
import CoreHaptics

/// 按键反馈：**声音 + 震动**（各带独立开关，均存 config.json）。
/// · 声音：改用 AVAudioPlayer + AVAudioSession(.ambient) 播放随包键音——**跟随手机媒体音量**、
///   随静音键静音。之前用 AudioServicesPlaySystemSound 走的是"系统提醒音"音量、不跟媒体音量滑块，
///   所以把音量调小键音仍满响（连打还会叠加），改用 AVAudioPlayer 解决。
/// · 震动：优先 CoreHaptics 瞬态（intensity 0.1 / sharpness 0.4 轻）；失败兜底 1519。
/// · 开关门控：`SettingsStore.shared().keyHapticLevel` / `.keySoundLevel`（>0 开）。
final class KeyFeedback {
    static let shared = KeyFeedback()

    private var hapticEngine: CHHapticEngine?

    // 声音：多实例轮换，允许连打/长按删除时重叠不“卡音量”，全部跟随系统媒体音量。
    private var normalPlayers: [AVAudioPlayer] = []
    private var deletePlayers: [AVAudioPlayer] = []
    private var normalIdx = 0
    private var deleteIdx = 0
    private var audioSessionReady = false
    private let soundVolume: Float = 0.9

    private init() {
        setupHaptics()
        setupSounds()
    }

    deinit {
        hapticEngine?.stop(completionHandler: nil)
        normalPlayers.forEach { $0.stop() }
        deletePlayers.forEach { $0.stop() }
    }

    // MARK: - 声音（AVAudioPlayer，跟随系统音量）

    private func setupSounds() {
        normalPlayers = Self.makePlayers(named: "1_normal", count: 4)
        deletePlayers = Self.makePlayers(named: "2_delete", count: 2)
    }

    private static func makePlayers(named name: String, count: Int) -> [AVAudioPlayer] {
        let url = Bundle.main.url(forResource: name, withExtension: "wav")
            ?? Bundle.main.url(forResource: name, withExtension: "wav", subdirectory: "Sounds")
        guard let url else { return [] }
        var out: [AVAudioPlayer] = []
        for _ in 0..<count {
            if let p = try? AVAudioPlayer(contentsOf: url) {
                p.prepareToPlay()
                p.volume = 0.9
                out.append(p)
            }
        }
        return out
    }

    /// .ambient：跟随媒体音量、随静音键静音、可与其他音频混合（适合键盘键音）。
    private func activateSessionIfNeeded() {
        guard !audioSessionReady else { return }
        audioSessionReady = true
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        try? s.setActive(true)
    }

    private func playNormal() {
        guard !normalPlayers.isEmpty else { return }
        activateSessionIfNeeded()
        let p = normalPlayers[normalIdx % normalPlayers.count]
        normalIdx = (normalIdx + 1) % normalPlayers.count
        p.currentTime = 0
        p.volume = soundVolume
        p.play()
    }

    private func playDeleteClip() {
        guard !deletePlayers.isEmpty else { playNormal(); return }
        activateSessionIfNeeded()
        let p = deletePlayers[deleteIdx % deletePlayers.count]
        deleteIdx = (deleteIdx + 1) % deletePlayers.count
        p.currentTime = 0
        p.volume = soundVolume
        p.play()
    }

    /// 普通键音（受声音开关门控）。
    private func playSound() {
        guard SettingsStore.shared().keySoundLevel > 0 else { return }
        playNormal()
    }

    /// 删除键音。
    private func playDeleteSound() {
        guard SettingsStore.shared().keySoundLevel > 0 else { return }
        playDeleteClip()
    }

    /// 设置面板试听：只出普通键音（不动震动）。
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
            } catch {
                // 保持 nil → playHaptic 走 1519 兜底
            }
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
            } catch {
                // 落到 1519 兜底
            }
        }
        AudioServicesPlaySystemSound(1519)
    }
}
