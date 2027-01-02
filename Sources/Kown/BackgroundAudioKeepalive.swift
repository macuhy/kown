import Foundation
#if os(iOS)
import AVFoundation
import UIKit
#endif

/// iOS 流式时播一段循环的**无声** PCM,触发 `UIBackgroundModes: audio`,
/// 让 app 切到后台 / 锁屏后仍持有网络连接,SSE 不被系统 kill。
/// 流结束/失败/取消时必须 `stop()`,否则一直占着音频会话(虽然听不到)。
/// macOS 上整段 no-op。
@MainActor
final class BackgroundAudioKeepalive {
    static let shared = BackgroundAudioKeepalive()

    #if os(iOS)
    private var player: AVAudioPlayer?
    /// 本对象是否已把 AVAudioSession 置为激活态。只在自己激活过时才去 deactivate,
    /// 避免 stop() 在从未 start 的路径(取消 / 后台到期)上误停用别人的音频会话。
    private var sessionActivatedBySelf = false
    private var interruptionObserver: NSObjectProtocol?
    #endif

    /// 保活是否在播放中(单测 / 诊断用;macOS 恒为 false)。
    var isActive: Bool {
        #if os(iOS)
        return player != nil
        #else
        return false
        #endif
    }

    /// 来电 / Siri / 闹钟等打断结束后是否应自动恢复静音保活(纯函数,单测覆盖)。
    /// 只有「保活本应在跑」且系统给了 `.shouldResume` 时才恢复。
    nonisolated static func shouldResumeAfterInterruption(
        ended: Bool,
        shouldResumeOption: Bool,
        keepaliveWanted: Bool
    ) -> Bool {
        ended && shouldResumeOption && keepaliveWanted
    }

    /// 播客正在播放时天然持有 `.playback` 后台音频会话，静音保活绝不抢占/覆盖其 `AVAudioSession` 分类。
    nonisolated static func shouldAcquireKeepaliveSession(isPodcastPlaying: Bool) -> Bool {
        !isPodcastPlaying
    }

    /// SSE 结束停止保活时：若双人播客仍在播放，绝不调用 `setActive(false)` 掐断播客共享音频会话。
    nonisolated static func shouldDeactivateSharedSessionOnStop(
        wasKeepaliveActive: Bool,
        isPodcastPlaying: Bool
    ) -> Bool {
        wasKeepaliveActive && !isPodcastPlaying
    }

    func start() {
        #if os(iOS)
        guard player == nil else { return }
        guard Self.shouldAcquireKeepaliveSession(isPodcastPlaying: PodcastPlayerController.shared.isPlaying) else {
            return
        }
        installInterruptionObserverIfNeeded()
        do {
            let session = AVAudioSession.sharedInstance()
            // .playback + .mixWithOthers → 不打断用户正在听的音乐/播客
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true, options: [])
            sessionActivatedBySelf = true
            let data = Self.makeSilenceWAV(seconds: 1.0)
            let p = try AVAudioPlayer(data: data)
            p.numberOfLoops = -1
            p.volume = 0
            p.prepareToPlay()
            p.play()
            player = p
        } catch {
            // 静默失败 — 后台保活只是 best-effort,失败不能阻塞业务
        }
        #endif
    }

    func stop() {
        #if os(iOS)
        let wasActive = player != nil || sessionActivatedBySelf
        player?.stop()
        player = nil
        guard wasActive else { return }
        sessionActivatedBySelf = false
        guard Self.shouldDeactivateSharedSessionOnStop(
            wasKeepaliveActive: wasActive,
            isPodcastPlaying: PodcastPlayerController.shared.isPlaying
        ) else { return }
        // 带 .notifyOthersOnDeactivation:被 mixWithOthers 压低音量的音乐/播客能及时恢复。
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        #endif
    }

    #if os(iOS)
    /// 打断开始时系统已暂停播放;打断结束且带 `.shouldResume` 时重新激活会话并续播,
    /// 否则流式请求在来电挂断后会因为没有后台音频而被系统挂起。
    private func installInterruptionObserverIfNeeded() {
        guard interruptionObserver == nil else { return }
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { note in
            let typeRaw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let optionsRaw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let ended = typeRaw.flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .ended
            let shouldResume = AVAudioSession.InterruptionOptions(rawValue: optionsRaw).contains(.shouldResume)
            MainActor.assumeIsolated {
                BackgroundAudioKeepalive.shared.handleInterruption(ended: ended, shouldResume: shouldResume)
            }
        }
    }

    private func handleInterruption(ended: Bool, shouldResume: Bool) {
        guard !PodcastPlayerController.shared.isPlaying else { return }
        guard Self.shouldResumeAfterInterruption(
            ended: ended,
            shouldResumeOption: shouldResume,
            keepaliveWanted: player != nil
        ), let player else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(true, options: [])
            sessionActivatedBySelf = true
            if !player.isPlaying { player.play() }
        } catch {
            // best-effort:恢复失败不影响业务,下次 start() 会重建
        }
    }
    #endif

    #if os(iOS)
    /// 在内存里手搓一段 1 秒静音的 WAV(16-bit PCM mono 8kHz),约 16KB,不用 bundle 文件。
    private static func makeSilenceWAV(seconds: Double, sampleRate: Double = 8000) -> Data {
        let numSamples = Int(seconds * sampleRate)
        let bytesPerSample = 2
        let dataSize = numSamples * bytesPerSample
        var data = Data()
        func append32(_ v: UInt32) { var le = v.littleEndian; data.append(Data(bytes: &le, count: 4)) }
        func append16(_ v: UInt16) { var le = v.littleEndian; data.append(Data(bytes: &le, count: 2)) }

        data.append("RIFF".data(using: .ascii)!)
        append32(UInt32(36 + dataSize))
        data.append("WAVE".data(using: .ascii)!)
        data.append("fmt ".data(using: .ascii)!)
        append32(16)               // PCM subchunk size
        append16(1)                // PCM format
        append16(1)                // 1 channel
        append32(UInt32(sampleRate))
        append32(UInt32(sampleRate * 2))   // byte rate
        append16(2)                // block align
        append16(16)               // bits per sample
        data.append("data".data(using: .ascii)!)
        append32(UInt32(dataSize))
        data.append(Data(count: dataSize))
        return data
    }
    #endif
}
