import Foundation
@preconcurrency import AVFoundation
import CoreGraphics
import CoreText
import CoreVideo
import CoreMedia

// MARK: - 动态声波短视频（1080p MP4 Audiogram）配置、进度与校验模型

/// 输出视频清晰度预设（基于画幅短边像素，保证偶数对齐以兼容 H.264）。
enum SocialAudiogramResolution: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case fullHD1080p
    case hd720p
    case preview360p

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .fullHD1080p: return "1080p 高清"
        case .hd720p:      return "720p 标清"
        case .preview360p: return "360p 快速预览"
        }
    }

    var shortEdgePixels: Int {
        switch self {
        case .fullHD1080p: return 1080
        case .hd720p:      return 720
        case .preview360p: return 360
        }
    }

    var targetBitRate: Int {
        switch self {
        case .fullHD1080p: return 6_000_000
        case .hd720p:      return 3_200_000
        case .preview360p: return 1_000_000
        }
    }
}

/// 与音频时间轴同步的金句/播客字幕片段。
struct SocialAudiogramSubtitleSegment: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var speaker: String
    var text: String
    var startTime: TimeInterval
    var endTime: TimeInterval

    init(
        id: UUID = UUID(),
        speaker: String,
        text: String,
        startTime: TimeInterval,
        endTime: TimeInterval
    ) {
        self.id = id
        self.speaker = speaker
        self.text = text
        self.startTime = max(0, startTime)
        self.endTime = max(self.startTime + 0.2, endTime)
    }
}

/// MP4 动态声波视频导出配置。
struct SocialAudiogramConfig: Equatable, Sendable {
    var quote: SocialQuoteHighlight
    var contrastingPair: SocialContrastingQuotePair?
    var subtitles: [SocialAudiogramSubtitleSegment]
    var style: SocialQuotePosterStyle
    var aspectRatio: SocialQuoteAspectRatio
    var resolution: SocialAudiogramResolution
    var fps: Int
    /// 目标导出时长（秒）；若绑定本地音频且未手动截断，默认取音频裁剪区间的真实时长。
    var durationSeconds: Double
    /// 本地音频起始裁剪点（秒）。
    var clipStartSeconds: Double
    /// 本地音频结束裁剪点（秒）；nil 表示从 clipStartSeconds 往后取 durationSeconds。
    var clipEndSeconds: Double?
    /// 任意本地音频文件路径（如 `PodcastStudioService` 产出的 `.m4a`）；nil 时自动生成静音演示轨。
    var audioURL: URL?
    var barCount: Int
    var showWatermark: Bool
    var watermarkText: String

    init(
        quote: SocialQuoteHighlight,
        contrastingPair: SocialContrastingQuotePair? = nil,
        subtitles: [SocialAudiogramSubtitleSegment] = [],
        style: SocialQuotePosterStyle = .vinylRecord,
        aspectRatio: SocialQuoteAspectRatio = .vertical9x16,
        resolution: SocialAudiogramResolution = .fullHD1080p,
        fps: Int = 30,
        durationSeconds: Double = 8.0,
        clipStartSeconds: Double = 0,
        clipEndSeconds: Double? = nil,
        audioURL: URL? = nil,
        barCount: Int = 36,
        showWatermark: Bool = true,
        watermarkText: String = "KOWN · AI 播客声波工坊"
    ) {
        self.quote = quote
        self.contrastingPair = contrastingPair
        self.subtitles = subtitles
        self.style = style
        self.aspectRatio = aspectRatio
        self.resolution = resolution
        self.fps = max(12, min(60, fps))
        self.durationSeconds = max(0.5, min(180.0, durationSeconds))
        self.clipStartSeconds = max(0, clipStartSeconds)
        self.clipEndSeconds = clipEndSeconds
        self.audioURL = audioURL
        self.barCount = max(12, min(64, barCount))
        self.showWatermark = showWatermark
        self.watermarkText = watermarkText
    }

    var pixelSize: (width: Int, height: Int) {
        aspectRatio.pixelSize(shortEdge: resolution.shortEdgePixels)
    }

    /// 将当前金句或播客逐句台本整理为严格单调、零重叠、边界对齐的视频时间轴字幕；
    /// 当单段长金句无自定义字幕且视频时长充足时，自动按自然呼吸短句权重切分同步字幕，避免静态刷屏。
    func resolvedSubtitles(for totalDuration: Double) -> [SocialAudiogramSubtitleSegment] {
        let validDuration = max(0.5, totalDuration)
        if !subtitles.isEmpty {
            let sorted = subtitles.sorted { lhs, rhs in
                if lhs.startTime == rhs.startTime { return lhs.endTime < rhs.endTime }
                return lhs.startTime < rhs.startTime
            }
            var normalized: [SocialAudiogramSubtitleSegment] = []
            var cursor: TimeInterval = 0
            for raw in sorted {
                let cleanText = SocialTextSanitizer.cleanInlineForCard(raw.text)
                guard !cleanText.isEmpty else { continue }
                let clampedStart = min(validDuration, max(cursor, raw.startTime))
                let rawEnd = min(validDuration, max(clampedStart, raw.endTime))
                guard rawEnd - clampedStart >= 0.08 else { continue }
                normalized.append(
                    SocialAudiogramSubtitleSegment(
                        id: raw.id,
                        speaker: raw.speaker,
                        text: cleanText,
                        startTime: clampedStart,
                        endTime: rawEnd
                    )
                )
                cursor = rawEnd
            }
            if !normalized.isEmpty {
                return normalized
            }
        }
        if let pair = contrastingPair, style == .dualAIDialogue {
            let leftText = SocialTextSanitizer.cleanInlineForCard(pair.leftQuote.text)
            let rightText = SocialTextSanitizer.cleanInlineForCard(pair.rightQuote.text)
            let leftWeight = max(1.0, SpeechDurationEstimator.visualChineseWidth(of: leftText))
            let rightWeight = max(1.0, SpeechDurationEstimator.visualChineseWidth(of: rightText))
            let splitRatio = min(0.65, max(0.35, leftWeight / (leftWeight + rightWeight)))
            let mid = validDuration * splitRatio
            return [
                SocialAudiogramSubtitleSegment(
                    speaker: pair.leftQuote.speaker,
                    text: leftText,
                    startTime: 0,
                    endTime: mid
                ),
                SocialAudiogramSubtitleSegment(
                    speaker: pair.rightQuote.speaker,
                    text: rightText,
                    startTime: mid,
                    endTime: validDuration
                )
            ]
        }

        let cleanedQuote = SocialTextSanitizer.cleanInlineForCard(quote.text)
        let visualWidth = SpeechDurationEstimator.visualChineseWidth(of: cleanedQuote)
        if visualWidth > 26.0, validDuration >= 2.4 {
            let phrases = ShortVideoScriptService.splitIntoBreathPhrases(
                cleanedQuote,
                options: ShortVideoSubtitleOptions(
                    maxChineseCharsPerLine: 22,
                    stripTrailingSoftPunctuation: false,
                    minimumCueDuration: 0.6
                )
            )
            if phrases.count >= 2 {
                let weights = phrases.map { max(1.0, SpeechDurationEstimator.visualChineseWidth(of: $0)) }
                let totalWeight = weights.reduce(0, +)
                var segments: [SocialAudiogramSubtitleSegment] = []
                var cursor: TimeInterval = 0
                for (idx, phrase) in phrases.enumerated() {
                    let end: TimeInterval
                    if idx == phrases.count - 1 {
                        end = validDuration
                    } else {
                        end = min(validDuration, cursor + validDuration * (weights[idx] / totalWeight))
                    }
                    if end > cursor {
                        segments.append(
                            SocialAudiogramSubtitleSegment(
                                speaker: quote.speaker,
                                text: phrase,
                                startTime: cursor,
                                endTime: end
                            )
                        )
                        cursor = end
                    }
                }
                if !segments.isEmpty {
                    return segments
                }
            }
        }

        return [
            SocialAudiogramSubtitleSegment(
                speaker: quote.speaker,
                text: cleanedQuote.isEmpty ? quote.text : cleanedQuote,
                startTime: 0,
                endTime: validDuration
            )
        ]
    }
}

/// 导出阶段与实时进度。
struct SocialAudiogramProgress: Equatable, Sendable {
    enum Phase: String, Sendable {
        case preparingAudio
        case renderingVideo
        case finalizing

        var displayName: String {
            switch self {
            case .preparingAudio: return "解析音频与计算声波包络…"
            case .renderingVideo: return "渲染 1080p 动态声波帧并合成 MP4…"
            case .finalizing:     return "封装音视频轨道…"
            }
        }
    }

    var phase: Phase
    var fractionCompleted: Double
    var renderedFrames: Int
    var totalFrames: Int
}

/// MP4 导出成功后的产物描述。
struct SocialAudiogramExportResult: Equatable, Sendable {
    let outputURL: URL
    let pixelWidth: Int
    let pixelHeight: Int
    let durationSeconds: Double
    let frameCount: Int
    let fileSizeBytes: Int64
    let hasAudioTrack: Bool
    let usedExternalAudio: Bool
    let waveformSampleCount: Int
}

/// MP4 文件头与轨道有效性校验结果（供单测与导出后自检使用）。
struct SocialAudiogramMP4Inspection: Equatable, Sendable {
    let fileExists: Bool
    let fileSizeBytes: Int64
    let hasValidISOFTYPHeader: Bool
    let hasVideoTrack: Bool
    let hasAudioTrack: Bool
    let videoPixelWidth: Int
    let videoPixelHeight: Int
    let durationSeconds: Double
}

/// 声波短视频合成错误类型。
enum SocialAudiogramExporterError: LocalizedError, Equatable {
    case invalidDimensions
    case writerCreationFailed(String)
    case pixelBufferCreationFailed
    case audioSampleBufferFailed
    case writerFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidDimensions:
            return "视频分辨率无效，宽高必须大于 0。"
        case .writerCreationFailed(let detail):
            return "无法初始化 MP4 编码器：\(detail)"
        case .pixelBufferCreationFailed:
            return "无法分配视频帧像素缓冲区。"
        case .audioSampleBufferFailed:
            return "音频帧封装失败。"
        case .writerFailed(let detail):
            return "MP4 合成写入失败：\(detail)"
        }
    }
}

// MARK: - 跨平台 AVAssetWriter 1080p MP4 动态声波短视频合成引擎（macOS + iOS）

enum SocialAudiogramExporter {

    static let canonicalAudioSampleRate: Int = 44_100
    static let audioChunkFrameCount: Int = 1024

    // MARK: - 1. 音频读取与真实包络波形提取

    /// 解码结果：统一规范为 44.1kHz 单声道 16-bit Signed Int PCM，便于波形计算与无死锁同步封装。
    private struct DecodedAudioClip: Sendable {
        let pcmSamples: [Int16]
        let durationSeconds: Double
        let usedExternalAudio: Bool
    }

    /// 从任意本地音频文件（如 `.m4a`/`.wav`/`.mp3`）提取真实 RMS 声波包络（0.08...1.0）；
    /// 当 `audioURL == nil` 或音频不可读时自动回退为自然语流节奏的演示包络。
    static func extractWaveformEnvelope(
        from audioURL: URL?,
        startTime: Double = 0,
        duration: Double = 8.0,
        sampleBuckets: Int = 96
    ) async -> [Float] {
        let bucketCount = max(12, sampleBuckets)
        let clip = await loadOrSynthesizeAudio(
            from: audioURL,
            clipStart: startTime,
            clipEnd: startTime + max(0.5, duration),
            fallbackDuration: duration
        )
        if clip.usedExternalAudio {
            return computeEnvelope(from: clip.pcmSamples, buckets: bucketCount)
        }
        return synthesizedSpeechEnvelope(buckets: bucketCount, seedText: audioURL?.lastPathComponent ?? "kown-audiogram")
    }

    /// 从 16-bit PCM 样本计算归一化 RMS 包络（带轻度时间平滑，使声波柱律动自然）。
    static func computeEnvelope(from pcmSamples: [Int16], buckets: Int) -> [Float] {
        let count = max(8, buckets)
        guard !pcmSamples.isEmpty else {
            return [Float](repeating: 0.12, count: count)
        }

        let samplesPerBucket = max(1, pcmSamples.count / count)
        var rawRMS = [Float](repeating: 0, count: count)
        var peakRMS: Float = 0.0001

        for b in 0..<count {
            let startIdx = b * samplesPerBucket
            let endIdx = (b == count - 1) ? pcmSamples.count : min(pcmSamples.count, startIdx + samplesPerBucket)
            guard startIdx < endIdx else { continue }
            var sumSq: Double = 0
            for i in startIdx..<endIdx {
                let norm = Double(pcmSamples[i]) / 32768.0
                sumSq += norm * norm
            }
            let rms = Float(sqrt(sumSq / Double(endIdx - startIdx)))
            rawRMS[b] = rms
            if rms > peakRMS { peakRMS = rms }
        }

        // 若整段音频近乎完全静音，返回平缓低底噪包络而非 NaN/全满
        if peakRMS < 0.002 {
            return [Float](repeating: 0.10, count: count)
        }

        var normalized = rawRMS.map { rms -> Float in
            let ratio = pow(Double(rms / peakRMS), 0.72)
            return Float(max(0.08, min(1.0, 0.08 + 0.92 * ratio)))
        }

        // 三点加权平滑，避免相邻柱子剧烈闪烁
        if normalized.count >= 3 {
            var smoothed = normalized
            for i in 1..<(normalized.count - 1) {
                smoothed[i] = normalized[i - 1] * 0.20 + normalized[i] * 0.60 + normalized[i + 1] * 0.20
            }
            normalized = smoothed
        }
        return normalized
    }

    /// 无音频时的自然语流节奏演示包络（供静音演示轨与 SwiftUI 实时预览复用）。
    static func synthesizedSpeechEnvelope(buckets: Int, seedText: String) -> [Float] {
        let count = max(8, buckets)
        let seed = seedText.unicodeScalars.reduce(UInt64(29)) { ($0 &* 31) &+ UInt64($1.value) }
        return (0..<count).map { idx in
            let t = Double(idx) / Double(max(1, count - 1))
            let syllable = abs(sin(t * .pi * 9.5 + Double(seed % 11)))
            let phraseGate = (sin(t * .pi * 2.4 + 0.4) > -0.68) ? 1.0 : 0.22
            let micro = 0.5 + 0.5 * cos(t * .pi * 23.0 + Double((seed / 5) % 7))
            let level = 0.12 + 0.84 * phraseGate * (0.68 * syllable + 0.32 * micro)
            return Float(max(0.10, min(1.0, level)))
        }
    }

    /// 计算某一帧时刻 `time` 对应的实时动态声波柱高度数组（CoreGraphics 视频帧与 SwiftUI 预览共用）。
    static func animatedBarLevels(
        envelope: [Float],
        at time: Double,
        duration: Double,
        barCount: Int
    ) -> [Float] {
        let count = max(8, barCount)
        let source = envelope.isEmpty ? [Float](repeating: 0.35, count: count) : envelope
        let safeDuration = max(0.5, duration)
        let progress = max(0, min(1, time / safeDuration))
        let centerPos = progress * Double(max(1, source.count - 1))

        return (0..<count).map { barIdx in
            let normPos = Double(barIdx) / Double(max(1, count - 1))
            // 将音频包络窗口围绕当前播放进度展开，并叠加频谱分布与平滑律动
            let windowOffset = (normPos - 0.5) * Double(min(source.count, max(12, count / 2)))
            let rawSamplePos = centerPos + windowOffset
            let wrappedPos = ((rawSamplePos.truncatingRemainder(dividingBy: Double(source.count))) + Double(source.count))
                .truncatingRemainder(dividingBy: Double(source.count))
            let idx0 = Int(wrappedPos) % source.count
            let idx1 = (idx0 + 1) % source.count
            let frac = Float(wrappedPos - floor(wrappedPos))
            let envEnergy = source[idx0] * (1 - frac) + source[idx1] * frac

            // 中间高、两侧略收敛的声波形态 + 细微频段谐波
            let arch = Float(0.45 + 0.55 * sin(normPos * .pi))
            let harmonic = Float(0.76 + 0.24 * sin(time * 8.5 + Double(barIdx) * 0.62))
            let height = envEnergy * arch * harmonic
            return max(0.10, min(1.0, height))
        }
    }

    /// 从 `PodcastEpisode` 构造对应片段的 `SocialAudiogramSubtitleSegment` 列表。
    static func buildSubtitles(
        from timedLines: [PodcastTimedLine],
        clipStart: TimeInterval,
        duration: TimeInterval
    ) -> [SocialAudiogramSubtitleSegment] {
        let clipEnd = clipStart + max(0.5, duration)
        return timedLines.compactMap { line in
            guard line.endTime > clipStart, line.startTime < clipEnd else { return nil }
            let relStart = max(0, line.startTime - clipStart)
            let relEnd = min(duration, line.endTime - clipStart)
            guard relEnd - relStart >= 0.15 else { return nil }
            return SocialAudiogramSubtitleSegment(
                speaker: line.speakerName,
                text: line.text,
                startTime: relStart,
                endTime: relEnd
            )
        }
    }

    // MARK: - 2. 核心 MP4 合成入口（AVAssetWriter + CoreGraphics + AAC 音轨）

    /// 将金句、动态声波与音频轨道合成为标准 `.mp4`（H.264 + AAC）视频文件。
    static func export(
        config: SocialAudiogramConfig,
        outputURL: URL,
        onProgress: (@Sendable (SocialAudiogramProgress) -> Void)? = nil
    ) async throws -> SocialAudiogramExportResult {
        try Task.checkCancellation()

        let (width, height) = config.pixelSize
        guard width > 0, height > 0 else {
            throw SocialAudiogramExporterError.invalidDimensions
        }

        // 确保父目录存在并清理旧同名文件
        let fm = FileManager.default
        let parentDir = outputURL.deletingLastPathComponent()
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
        if fm.fileExists(atPath: outputURL.path) {
            try? fm.removeItem(at: outputURL)
        }

        onProgress?(SocialAudiogramProgress(phase: .preparingAudio, fractionCompleted: 0.04, renderedFrames: 0, totalFrames: 1))

        // Step 1: 读取/裁剪本地音频或生成静音 PCM 轨 + 提取声波包络
        let decodedAudio = await loadOrSynthesizeAudio(
            from: config.audioURL,
            clipStart: config.clipStartSeconds,
            clipEnd: config.clipEndSeconds,
            fallbackDuration: config.durationSeconds
        )
        try Task.checkCancellation()

        let actualDuration = max(0.5, decodedAudio.durationSeconds)
        let totalFrames = max(1, Int((actualDuration * Double(config.fps)).rounded()))
        let envelopeBuckets = max(48, min(360, totalFrames))
        let envelope: [Float] = decodedAudio.usedExternalAudio
            ? computeEnvelope(from: decodedAudio.pcmSamples, buckets: envelopeBuckets)
            : synthesizedSpeechEnvelope(buckets: envelopeBuckets, seedText: config.quote.text)
        let subtitles = config.resolvedSubtitles(for: actualDuration)

        // Step 2: 初始化 AVAssetWriter（H.264 视频轨 + AAC 音频轨）
        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        } catch {
            throw SocialAudiogramExporterError.writerCreationFailed(error.localizedDescription)
        }
        writer.shouldOptimizeForNetworkUse = true

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: config.resolution.targetBitRate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalKey: config.fps
            ]
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false

        let pixelBufferAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: pixelBufferAttrs
        )

        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: canonicalAudioSampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 128_000
        ]
        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        audioInput.expectsMediaDataInRealTime = false

        guard writer.canAdd(videoInput) else {
            throw SocialAudiogramExporterError.writerCreationFailed("无法添加 H.264 视频轨")
        }
        writer.add(videoInput)

        let includeAudio = writer.canAdd(audioInput)
        if includeAudio {
            writer.add(audioInput)
        }

        guard writer.startWriting() else {
            throw SocialAudiogramExporterError.writerCreationFailed(writer.error?.localizedDescription ?? "startWriting 失败")
        }
        writer.startSession(atSourceTime: .zero)

        // Step 3: 音视频时间交错写入，杜绝缓冲阻塞与死锁，同时每帧响应 Task 取消
        let audioFormatDesc = try createCanonicalAudioFormatDescription()
        var frameIndex = 0
        var audioSampleOffset = 0
        let totalAudioSamples = decodedAudio.pcmSamples.count
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        do {
            while frameIndex < totalFrames || (includeAudio && audioSampleOffset < totalAudioSamples) {
                try Task.checkCancellation()

                if writer.status == .failed {
                    throw SocialAudiogramExporterError.writerFailed(writer.error?.localizedDescription ?? "写入中断")
                }

                let videoTime = Double(frameIndex) / Double(config.fps)
                let audioTime = Double(audioSampleOffset) / Double(canonicalAudioSampleRate)
                let videoRemaining = frameIndex < totalFrames
                let audioRemaining = includeAudio && audioSampleOffset < totalAudioSamples

                // 优先推进时间进度落后的那一条轨，保持音画严格交错
                let shouldPushAudio = audioRemaining && (!videoRemaining || audioTime <= videoTime + 0.04)

                if shouldPushAudio {
                    if audioInput.isReadyForMoreMediaData {
                        let chunkLen = min(audioChunkFrameCount, totalAudioSamples - audioSampleOffset)
                        let sampleBuffer = try makePCMSampleBuffer(
                            from: decodedAudio.pcmSamples,
                            sampleOffset: audioSampleOffset,
                            frameCount: chunkLen,
                            formatDescription: audioFormatDesc
                        )
                        if !audioInput.append(sampleBuffer) {
                            throw SocialAudiogramExporterError.writerFailed(writer.error?.localizedDescription ?? "音频帧写入失败")
                        }
                        audioSampleOffset += chunkLen
                        continue
                    }
                }

                if videoRemaining {
                    if videoInput.isReadyForMoreMediaData {
                        let pixelBuffer = try acquirePixelBuffer(from: adaptor, width: width, height: height)
                        let barLevels = animatedBarLevels(
                            envelope: envelope,
                            at: videoTime,
                            duration: actualDuration,
                            barCount: config.barCount
                        )
                        autoreleasepool {
                            renderVideoFrame(
                                into: pixelBuffer,
                                width: width,
                                height: height,
                                colorSpace: colorSpace,
                                config: config,
                                subtitles: subtitles,
                                barLevels: barLevels,
                                currentTime: videoTime,
                                totalDuration: actualDuration
                            )
                        }
                        let pts = CMTime(value: Int64(frameIndex), timescale: CMTimeScale(config.fps))
                        if !adaptor.append(pixelBuffer, withPresentationTime: pts) {
                            throw SocialAudiogramExporterError.writerFailed(writer.error?.localizedDescription ?? "视频帧写入失败")
                        }
                        frameIndex += 1
                        if frameIndex == 1 || frameIndex % 3 == 0 || frameIndex == totalFrames {
                            let renderRatio = Double(frameIndex) / Double(totalFrames)
                            onProgress?(
                                SocialAudiogramProgress(
                                    phase: .renderingVideo,
                                    fractionCompleted: 0.08 + 0.84 * renderRatio,
                                    renderedFrames: frameIndex,
                                    totalFrames: totalFrames
                                )
                            )
                        }
                        continue
                    }
                }

                // 编码器缓冲区暂满时短暂让出时间片
                try await Task.sleep(nanoseconds: 4_000_000)
            }

            onProgress?(
                SocialAudiogramProgress(
                    phase: .finalizing,
                    fractionCompleted: 0.94,
                    renderedFrames: totalFrames,
                    totalFrames: totalFrames
                )
            )

            videoInput.markAsFinished()
            if includeAudio {
                audioInput.markAsFinished()
            }

            await writer.finishWriting()

            try Task.checkCancellation()
            guard writer.status == .completed else {
                throw SocialAudiogramExporterError.writerFailed(writer.error?.localizedDescription ?? "finishWriting 未完成")
            }

            let attrs = try fm.attributesOfItem(atPath: outputURL.path)
            let fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0

            onProgress?(
                SocialAudiogramProgress(
                    phase: .finalizing,
                    fractionCompleted: 1.0,
                    renderedFrames: totalFrames,
                    totalFrames: totalFrames
                )
            )

            return SocialAudiogramExportResult(
                outputURL: outputURL,
                pixelWidth: width,
                pixelHeight: height,
                durationSeconds: actualDuration,
                frameCount: totalFrames,
                fileSizeBytes: fileSize,
                hasAudioTrack: includeAudio,
                usedExternalAudio: decodedAudio.usedExternalAudio,
                waveformSampleCount: envelope.count
            )
        } catch {
            writer.cancelWriting()
            try? fm.removeItem(at: outputURL)
            throw error
        }
    }

    /// 校验导出的 `.mp4` 文件头（ISO BMFF `ftyp`）以及音视频轨道元数据。
    static func inspectMP4(at url: URL) async throws -> SocialAudiogramMP4Inspection {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else {
            return SocialAudiogramMP4Inspection(
                fileExists: false,
                fileSizeBytes: 0,
                hasValidISOFTYPHeader: false,
                hasVideoTrack: false,
                hasAudioTrack: false,
                videoPixelWidth: 0,
                videoPixelHeight: 0,
                durationSeconds: 0
            )
        }

        let attrs = try fm.attributesOfItem(atPath: url.path)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0

        // 检查 ISO BMFF / MP4 文件头：偏移 4..8 为 ASCII "ftyp"
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let headerBytes = (try? handle.read(upToCount: 16)) ?? Data()
        let hasFTYP: Bool = {
            guard headerBytes.count >= 8 else { return false }
            let boxType = String(decoding: headerBytes[4..<8], as: UTF8.self)
            return boxType == "ftyp"
        }()

        let asset = AVURLAsset(url: url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let cmDuration = try await asset.load(.duration)
        let durationSecs = cmDuration.isNumeric ? max(0, CMTimeGetSeconds(cmDuration)) : 0

        var videoWidth = 0
        var videoHeight = 0
        if let vTrack = videoTracks.first {
            let naturalSize = try await vTrack.load(.naturalSize)
            videoWidth = Int(abs(naturalSize.width).rounded())
            videoHeight = Int(abs(naturalSize.height).rounded())
        }

        return SocialAudiogramMP4Inspection(
            fileExists: true,
            fileSizeBytes: size,
            hasValidISOFTYPHeader: hasFTYP,
            hasVideoTrack: !videoTracks.isEmpty,
            hasAudioTrack: !audioTracks.isEmpty,
            videoPixelWidth: videoWidth,
            videoPixelHeight: videoHeight,
            durationSeconds: durationSecs
        )
    }

    /// 生成建议的 `.mp4` 导出文件名。
    static func suggestedFileName(for config: SocialAudiogramConfig) -> String {
        let base = (config.quote.contextTitle.isEmpty ? config.quote.speaker : config.quote.contextTitle)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = base.isEmpty ? "Kown-声波短视频" : String(base.prefix(20))
        let ratioTag = config.aspectRatio.shortBadge.replacingOccurrences(of: ":", with: "x")
        return "\(stem)-\(config.style.displayName)-\(ratioTag)-\(config.resolution.shortEdgePixels)p.mp4"
    }

    // MARK: - 3. 内部音频解码与静音轨构造

    private static func loadOrSynthesizeAudio(
        from audioURL: URL?,
        clipStart: Double,
        clipEnd: Double?,
        fallbackDuration: Double
    ) async -> DecodedAudioClip {
        if let url = audioURL, FileManager.default.fileExists(atPath: url.path) {
            if let decoded = await decodeLocalAudioToPCM(url: url, clipStart: clipStart, clipEnd: clipEnd, maxFallbackDuration: fallbackDuration) {
                return decoded
            }
        }
        let dur = max(0.5, fallbackDuration)
        let sampleCount = max(audioChunkFrameCount, Int((dur * Double(canonicalAudioSampleRate)).rounded()))
        return DecodedAudioClip(
            pcmSamples: [Int16](repeating: 0, count: sampleCount),
            durationSeconds: Double(sampleCount) / Double(canonicalAudioSampleRate),
            usedExternalAudio: false
        )
    }

    private static func decodeLocalAudioToPCM(
        url: URL,
        clipStart: Double,
        clipEnd: Double?,
        maxFallbackDuration: Double
    ) async -> DecodedAudioClip? {
        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio),
              let audioTrack = tracks.first else {
            return nil
        }

        let rawDuration = (try? await asset.load(.duration)) ?? .zero
        let totalSecs = rawDuration.isNumeric ? max(0, CMTimeGetSeconds(rawDuration)) : 0
        guard totalSecs > 0.1 else { return nil }

        let safeStart = max(0, min(clipStart, max(0, totalSecs - 0.25)))
        let requestedEnd = clipEnd ?? (safeStart + maxFallbackDuration)
        let safeEnd = max(safeStart + 0.25, min(totalSecs, requestedEnd))
        let clipDur = safeEnd - safeStart

        guard let reader = try? AVAssetReader(asset: asset) else { return nil }
        reader.timeRange = CMTimeRange(
            start: CMTime(seconds: safeStart, preferredTimescale: 600),
            duration: CMTime(seconds: clipDur, preferredTimescale: 600)
        )

        let outputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: canonicalAudioSampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let trackOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: outputSettings)
        trackOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(trackOutput) else { return nil }
        reader.add(trackOutput)
        guard reader.startReading() else { return nil }

        var samples: [Int16] = []
        samples.reserveCapacity(Int(clipDur * Double(canonicalAudioSampleRate)) + 2048)

        while reader.status == .reading {
            if Task.isCancelled {
                reader.cancelReading()
                return nil
            }
            guard let sampleBuffer = trackOutput.copyNextSampleBuffer() else { break }
            guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
            var lengthAtOffset = 0
            var totalLength = 0
            var dataPointer: UnsafeMutablePointer<Int8>?
            let status = CMBlockBufferGetDataPointer(
                blockBuffer,
                atOffset: 0,
                lengthAtOffsetOut: &lengthAtOffset,
                totalLengthOut: &totalLength,
                dataPointerOut: &dataPointer
            )
            if status == kCMBlockBufferNoErr, let ptr = dataPointer, totalLength >= 2 {
                let sampleCount = totalLength / MemoryLayout<Int16>.size
                ptr.withMemoryRebound(to: Int16.self, capacity: sampleCount) { int16Ptr in
                    let buf = UnsafeBufferPointer(start: int16Ptr, count: sampleCount)
                    samples.append(contentsOf: buf)
                }
            }
        }

        guard !samples.isEmpty else { return nil }
        let actualSecs = Double(samples.count) / Double(canonicalAudioSampleRate)
        return DecodedAudioClip(pcmSamples: samples, durationSeconds: actualSecs, usedExternalAudio: true)
    }

    private static func createCanonicalAudioFormatDescription() throws -> CMAudioFormatDescription {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: Double(canonicalAudioSampleRate),
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 2,
            mFramesPerPacket: 1,
            mBytesPerFrame: 2,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 16,
            mReserved: 0
        )
        var desc: CMAudioFormatDescription?
        let status = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &desc
        )
        guard status == noErr, let formatDesc = desc else {
            throw SocialAudiogramExporterError.audioSampleBufferFailed
        }
        return formatDesc
    }

    private static func makePCMSampleBuffer(
        from allSamples: [Int16],
        sampleOffset: Int,
        frameCount: Int,
        formatDescription: CMAudioFormatDescription
    ) throws -> CMSampleBuffer {
        let byteCount = frameCount * MemoryLayout<Int16>.size
        var blockBuffer: CMBlockBuffer?
        let createStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: byteCount,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard createStatus == kCMBlockBufferNoErr, let block = blockBuffer else {
            throw SocialAudiogramExporterError.audioSampleBufferFailed
        }

        let slice = allSamples[sampleOffset..<(sampleOffset + frameCount)]
        let copyStatus: OSStatus = slice.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return -1 }
            return CMBlockBufferReplaceDataBytes(
                with: base,
                blockBuffer: block,
                offsetIntoDestination: 0,
                dataLength: byteCount
            )
        }
        guard copyStatus == kCMBlockBufferNoErr else {
            throw SocialAudiogramExporterError.audioSampleBufferFailed
        }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(canonicalAudioSampleRate)),
            presentationTimeStamp: CMTime(value: Int64(sampleOffset), timescale: CMTimeScale(canonicalAudioSampleRate)),
            decodeTimeStamp: .invalid
        )
        var sampleSize = MemoryLayout<Int16>.size
        var sampleBuffer: CMSampleBuffer?
        let sbStatus = CMSampleBufferCreate(
            allocator: kCFAllocatorDefault,
            dataBuffer: block,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: formatDescription,
            sampleCount: frameCount,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        guard sbStatus == noErr, let result = sampleBuffer else {
            throw SocialAudiogramExporterError.audioSampleBufferFailed
        }
        return result
    }

    private static func acquirePixelBuffer(
        from adaptor: AVAssetWriterInputPixelBufferAdaptor,
        width: Int,
        height: Int
    ) throws -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        if let pool = adaptor.pixelBufferPool {
            let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixelBuffer)
            if status == kCVReturnSuccess, let pb = pixelBuffer {
                return pb
            }
        }
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        let fallbackStatus = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pixelBuffer
        )
        guard fallbackStatus == kCVReturnSuccess, let pb = pixelBuffer else {
            throw SocialAudiogramExporterError.pixelBufferCreationFailed
        }
        return pb
    }

    // MARK: - 4. CoreGraphics + CoreText 逐帧高审美视频渲染器

    private struct ThemePalette {
        let bgTop: CGColor
        let bgBottom: CGColor
        let accent: CGColor
        let secondaryAccent: CGColor
        let textPrimary: CGColor
        let textSecondary: CGColor
        let cardSurface: CGColor
        let isLightPaper: Bool
    }

    private static func palette(for style: SocialQuotePosterStyle, colorSpace: CGColorSpace) -> ThemePalette {
        func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
            CGColor(colorSpace: colorSpace, components: [r, g, b, a])!
        }
        switch style {
        case .vinylRecord:
            return ThemePalette(
                bgTop: rgba(0.07, 0.06, 0.08),
                bgBottom: rgba(0.14, 0.09, 0.10),
                accent: rgba(0.94, 0.64, 0.34),
                secondaryAccent: rgba(0.84, 0.32, 0.22),
                textPrimary: rgba(0.98, 0.95, 0.90),
                textSecondary: rgba(0.86, 0.78, 0.68, 0.78),
                cardSurface: rgba(1, 1, 1, 0.06),
                isLightPaper: false
            )
        case .frostedLyrics:
            return ThemePalette(
                bgTop: rgba(0.16, 0.10, 0.36),
                bgBottom: rgba(0.08, 0.24, 0.44),
                accent: rgba(0.96, 0.44, 0.66),
                secondaryAccent: rgba(0.24, 0.80, 0.92),
                textPrimary: rgba(1.0, 1.0, 1.0),
                textSecondary: rgba(0.92, 0.94, 1.0, 0.78),
                cardSurface: rgba(1, 1, 1, 0.14),
                isLightPaper: false
            )
        case .newYorkerExcerpt:
            return ThemePalette(
                bgTop: rgba(0.98, 0.96, 0.92),
                bgBottom: rgba(0.95, 0.92, 0.86),
                accent: rgba(0.72, 0.16, 0.14),
                secondaryAccent: rgba(0.18, 0.18, 0.20),
                textPrimary: rgba(0.10, 0.10, 0.12),
                textSecondary: rgba(0.25, 0.24, 0.24, 0.75),
                cardSurface: rgba(0.10, 0.10, 0.12, 0.04),
                isLightPaper: true
            )
        case .geekTerminal:
            return ThemePalette(
                bgTop: rgba(0.04, 0.06, 0.09),
                bgBottom: rgba(0.07, 0.10, 0.15),
                accent: rgba(0.24, 0.92, 0.58),
                secondaryAccent: rgba(0.34, 0.80, 0.98),
                textPrimary: rgba(0.92, 0.98, 0.95),
                textSecondary: rgba(0.56, 0.86, 0.98, 0.82),
                cardSurface: rgba(0.08, 0.12, 0.18, 0.95),
                isLightPaper: false
            )
        case .dualAIDialogue:
            return ThemePalette(
                bgTop: rgba(0.08, 0.11, 0.19),
                bgBottom: rgba(0.06, 0.08, 0.15),
                accent: rgba(0.98, 0.84, 0.44),
                secondaryAccent: rgba(0.25, 0.62, 0.98),
                textPrimary: rgba(0.96, 0.97, 1.0),
                textSecondary: rgba(0.76, 0.84, 0.96, 0.80),
                cardSurface: rgba(1, 1, 1, 0.08),
                isLightPaper: false
            )
        }
    }

    private static func renderVideoFrame(
        into pixelBuffer: CVPixelBuffer,
        width: Int,
        height: Int,
        colorSpace: CGColorSpace,
        config: SocialAudiogramConfig,
        subtitles: [SocialAudiogramSubtitleSegment],
        barLevels: [Float],
        currentTime: Double,
        totalDuration: Double
    ) {
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

        guard let ctx = CGContext(
            data: baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return }

        let w = CGFloat(width)
        let h = CGFloat(height)
        let unit = w / 1080.0
        let pal = palette(for: config.style, colorSpace: colorSpace)

        // 1. 背景线性渐变
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: [pal.bgTop, pal.bgBottom] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [])
        }

        // 2. 风格特色装饰层
        drawStyleDecorations(
            in: ctx,
            width: w,
            height: h,
            unit: unit,
            style: config.style,
            palette: pal,
            colorSpace: colorSpace,
            currentTime: currentTime
        )

        // 3. 顶部节目与说话人徽标
        let activeSub = activeSubtitle(at: currentTime, in: subtitles)
        let speakerLabel = activeSub?.speaker ?? config.quote.speaker
        let contextLabel = config.quote.contextTitle.isEmpty ? config.style.displayName : config.quote.contextTitle

        let topMargin = 78.0 * unit
        let sideMargin = 76.0 * unit
        drawHeaderMeta(
            in: ctx,
            width: w,
            height: h,
            unit: unit,
            topMargin: topMargin,
            sideMargin: sideMargin,
            title: contextLabel,
            speaker: speakerLabel,
            timecode: "\(SocialShowNotesGenerator.formatTimestamp(currentTime)) / \(SocialShowNotesGenerator.formatTimestamp(totalDuration))",
            palette: pal,
            style: config.style
        )

        // 4. 同步金句字幕主体（居中偏上，自适应 1:1 / 3:4 / 9:16）
        let quoteText = activeSub?.text ?? config.quote.text
        let subtitleBoxTop: CGFloat
        let subtitleBoxHeight: CGFloat
        switch config.aspectRatio {
        case .square1x1:
            subtitleBoxTop = h * 0.64
            subtitleBoxHeight = h * 0.34
        case .portrait3x4:
            subtitleBoxTop = h * 0.63
            subtitleBoxHeight = h * 0.34
        case .vertical9x16:
            subtitleBoxTop = h * 0.60
            subtitleBoxHeight = h * 0.32
        }

        let subtitleRect = CGRect(
            x: sideMargin + 22 * unit,
            y: subtitleBoxTop - subtitleBoxHeight,
            width: w - (sideMargin + 22 * unit) * 2,
            height: subtitleBoxHeight
        )

        // 毛玻璃/终端/双AI 风格的字幕底板卡片
        if config.style == .frostedLyrics || config.style == .dualAIDialogue {
            let cardRect = subtitleRect.insetBy(dx: -26 * unit, dy: -22 * unit)
            let path = CGPath(roundedRect: cardRect, cornerWidth: 36 * unit, cornerHeight: 36 * unit, transform: nil)
            ctx.saveGState()
            ctx.addPath(path)
            ctx.setFillColor(pal.cardSurface)
            ctx.fillPath()
            ctx.addPath(path)
            ctx.setStrokeColor(pal.accent.copy(alpha: 0.38) ?? pal.accent)
            ctx.setLineWidth(2.2 * unit)
            ctx.strokePath()
            ctx.restoreGState()
        }

        let quoteFontSize: CGFloat = (config.aspectRatio == .square1x1 ? 46 : 54) * unit
        drawWrappedText(
            in: ctx,
            text: "“\(quoteText)”",
            rect: subtitleRect,
            fontSize: quoteFontSize,
            isMonospace: config.style == .geekTerminal,
            isSerif: config.style == .newYorkerExcerpt || config.style == .vinylRecord,
            color: pal.textPrimary,
            lineSpacing: 16 * unit
        )

        // 5. 动态律动声波柱区域
        let waveHeight = (config.aspectRatio == .square1x1 ? 150.0 : 210.0) * unit
        let waveY = (config.aspectRatio == .square1x1 ? 128.0 : 175.0) * unit
        let waveRect = CGRect(x: sideMargin, y: waveY, width: w - sideMargin * 2, height: waveHeight)
        drawDynamicWaveform(
            in: ctx,
            rect: waveRect,
            barLevels: barLevels,
            unit: unit,
            accent: pal.accent,
            secondaryAccent: pal.secondaryAccent,
            progressRatio: CGFloat(max(0, min(1, currentTime / max(0.5, totalDuration))))
        )

        // 6. 底部进度条与品牌水印
        let progressY = 92.0 * unit
        let progressRect = CGRect(x: sideMargin, y: progressY, width: w - sideMargin * 2, height: 8 * unit)
        drawProgressBar(
            in: ctx,
            rect: progressRect,
            progress: CGFloat(max(0, min(1, currentTime / max(0.5, totalDuration)))),
            trackColor: pal.textSecondary.copy(alpha: 0.25) ?? pal.textSecondary,
            fillColor: pal.accent
        )

        if config.showWatermark {
            let wmRect = CGRect(x: sideMargin, y: 34 * unit, width: w - sideMargin * 2, height: 38 * unit)
            drawWrappedText(
                in: ctx,
                text: config.watermarkText,
                rect: wmRect,
                fontSize: 24 * unit,
                isMonospace: true,
                isSerif: false,
                color: pal.textSecondary.copy(alpha: 0.65) ?? pal.textSecondary,
                lineSpacing: 4 * unit
            )
        }
    }

    private static func drawStyleDecorations(
        in ctx: CGContext,
        width: CGFloat,
        height: CGFloat,
        unit: CGFloat,
        style: SocialQuotePosterStyle,
        palette: ThemePalette,
        colorSpace: CGColorSpace,
        currentTime: Double
    ) {
        ctx.saveGState()
        defer { ctx.restoreGState() }

        switch style {
        case .vinylRecord:
            // 顶部旋转黑胶唱片（随帧时间真实匀速旋转）
            let radius = (height > width * 1.4 ? 176.0 : 124.0) * unit
            let center = CGPoint(x: width * 0.5, y: height * 0.77)

            // 暖色氛围光晕
            if let glow = CGGradient(
                colorsSpace: colorSpace,
                colors: [palette.accent.copy(alpha: 0.30)!, palette.accent.copy(alpha: 0.0)!] as CFArray,
                locations: [0, 1]
            ) {
                ctx.drawRadialGradient(glow, startCenter: center, startRadius: radius * 0.2, endCenter: center, endRadius: radius * 2.1, options: [])
            }

            ctx.translateBy(x: center.x, y: center.y)
            ctx.rotate(by: CGFloat(currentTime * 0.65))

            let discRect = CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2)
            ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.05, 0.05, 0.06, 1])!)
            ctx.fillEllipse(in: discRect)

            for mult in [0.88, 0.76, 0.64, 0.52] as [CGFloat] {
                let r = radius * mult
                ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [1, 1, 1, 0.10])!)
                ctx.setLineWidth(2.0 * unit)
                ctx.strokeEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
            }

            // 唱片高光扇形线（随旋转可见转动感）
            ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [1, 1, 1, 0.24])!)
            ctx.setLineWidth(14 * unit)
            ctx.addArc(center: .zero, radius: radius * 0.72, startAngle: 0.3, endAngle: 1.05, clockwise: false)
            ctx.strokePath()

            let labelR = radius * 0.35
            ctx.setFillColor(palette.secondaryAccent)
            ctx.fillEllipse(in: CGRect(x: -labelR, y: -labelR, width: labelR * 2, height: labelR * 2))

            let holeR = radius * 0.08
            ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.07, 0.07, 0.08, 1])!)
            ctx.fillEllipse(in: CGRect(x: -holeR, y: -holeR, width: holeR * 2, height: holeR * 2))

        case .frostedLyrics:
            // 动态弥散极光色球
            let drift = CGFloat(sin(currentTime * 0.9) * 55.0 * Double(unit))
            let orb1 = CGPoint(x: width * 0.22 + drift, y: height * 0.76)
            let orb2 = CGPoint(x: width * 0.80 - drift, y: height * 0.28)
            if let g1 = CGGradient(colorsSpace: colorSpace, colors: [palette.accent.copy(alpha: 0.46)!, palette.accent.copy(alpha: 0)!] as CFArray, locations: [0, 1]) {
                ctx.drawRadialGradient(g1, startCenter: orb1, startRadius: 10, endCenter: orb1, endRadius: 420 * unit, options: [])
            }
            if let g2 = CGGradient(colorsSpace: colorSpace, colors: [palette.secondaryAccent.copy(alpha: 0.40)!, palette.secondaryAccent.copy(alpha: 0)!] as CFArray, locations: [0, 1]) {
                ctx.drawRadialGradient(g2, startCenter: orb2, startRadius: 10, endCenter: orb2, endRadius: 440 * unit, options: [])
            }

        case .newYorkerExcerpt:
            // 典雅双线刊物画框
            let outer = CGRect(x: 34 * unit, y: 34 * unit, width: width - 68 * unit, height: height - 68 * unit)
            let inner = outer.insetBy(dx: 14 * unit, dy: 14 * unit)
            ctx.setStrokeColor(palette.textPrimary.copy(alpha: 0.72)!)
            ctx.setLineWidth(3.2 * unit)
            ctx.stroke(outer)
            ctx.setStrokeColor(palette.textPrimary.copy(alpha: 0.28)!)
            ctx.setLineWidth(1.5 * unit)
            ctx.stroke(inner)

        case .geekTerminal:
            // 碳黑终端圆角外框 + 红黄绿三点
            let frameRect = CGRect(x: 42 * unit, y: 42 * unit, width: width - 84 * unit, height: height - 84 * unit)
            let path = CGPath(roundedRect: frameRect, cornerWidth: 36 * unit, cornerHeight: 36 * unit, transform: nil)
            ctx.addPath(path)
            ctx.setFillColor(palette.cardSurface)
            ctx.fillPath()
            ctx.addPath(path)
            ctx.setStrokeColor(palette.accent.copy(alpha: 0.34)!)
            ctx.setLineWidth(2.4 * unit)
            ctx.strokePath()

            let dotColors: [CGColor] = [
                CGColor(colorSpace: colorSpace, components: [1.0, 0.37, 0.34, 1])!,
                CGColor(colorSpace: colorSpace, components: [1.0, 0.74, 0.18, 1])!,
                CGColor(colorSpace: colorSpace, components: [0.15, 0.79, 0.25, 1])!
            ]
            for (idx, dotColor) in dotColors.enumerated() {
                let cx = 86 * unit + CGFloat(idx) * 34 * unit
                let cy = height - 86 * unit
                ctx.setFillColor(dotColor)
                ctx.fillEllipse(in: CGRect(x: cx - 10 * unit, y: cy - 10 * unit, width: 20 * unit, height: 20 * unit))
            }

        case .dualAIDialogue:
            // 双视角微光斜切背景
            if let g = CGGradient(colorsSpace: colorSpace, colors: [palette.secondaryAccent.copy(alpha: 0.22)!, palette.secondaryAccent.copy(alpha: 0)!] as CFArray, locations: [0, 1]) {
                let c = CGPoint(x: width * 0.18, y: height * 0.80)
                ctx.drawRadialGradient(g, startCenter: c, startRadius: 10, endCenter: c, endRadius: 480 * unit, options: [])
            }
        }
    }

    private static func drawHeaderMeta(
        in ctx: CGContext,
        width: CGFloat,
        height: CGFloat,
        unit: CGFloat,
        topMargin: CGFloat,
        sideMargin: CGFloat,
        title: String,
        speaker: String,
        timecode: String,
        palette: ThemePalette,
        style: SocialQuotePosterStyle
    ) {
        let headerY = height - topMargin - (style == .geekTerminal ? 70 * unit : 48 * unit)
        let speakerRect = CGRect(x: sideMargin, y: headerY, width: (width - sideMargin * 2) * 0.68, height: 42 * unit)
        drawWrappedText(
            in: ctx,
            text: "\(speaker)  ·  \(title)",
            rect: speakerRect,
            fontSize: 28 * unit,
            isMonospace: style == .geekTerminal,
            isSerif: style == .newYorkerExcerpt,
            color: palette.accent,
            lineSpacing: 4 * unit
        )

        let tcRect = CGRect(x: width - sideMargin - 240 * unit, y: headerY, width: 240 * unit, height: 42 * unit)
        drawWrappedText(
            in: ctx,
            text: timecode,
            rect: tcRect,
            fontSize: 24 * unit,
            isMonospace: true,
            isSerif: false,
            color: palette.textSecondary,
            lineSpacing: 4 * unit
        )
    }

    private static func drawDynamicWaveform(
        in ctx: CGContext,
        rect: CGRect,
        barLevels: [Float],
        unit: CGFloat,
        accent: CGColor,
        secondaryAccent: CGColor,
        progressRatio: CGFloat
    ) {
        guard !barLevels.isEmpty else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }

        let count = barLevels.count
        let gap = 10.0 * unit
        let totalGap = gap * CGFloat(max(0, count - 1))
        let barWidth = max(4.0 * unit, (rect.width - totalGap) / CGFloat(count))
        let centerY = rect.midY

        for (idx, level) in barLevels.enumerated() {
            let x = rect.minX + CGFloat(idx) * (barWidth + gap)
            let clamped = CGFloat(max(0.08, min(1.0, level)))
            let barH = max(12.0 * unit, clamped * rect.height)
            let barRect = CGRect(x: x, y: centerY - barH * 0.5, width: barWidth, height: barH)
            let cornerR = min(barWidth * 0.5, barH * 0.5)
            let path = CGPath(roundedRect: barRect, cornerWidth: cornerR, cornerHeight: cornerR, transform: nil)

            let barFrac = CGFloat(idx) / CGFloat(max(1, count - 1))
            let isPassed = barFrac <= progressRatio
            ctx.addPath(path)
            ctx.setFillColor(isPassed ? accent : (secondaryAccent.copy(alpha: 0.55) ?? secondaryAccent))
            ctx.fillPath()
        }
    }

    private static func drawProgressBar(
        in ctx: CGContext,
        rect: CGRect,
        progress: CGFloat,
        trackColor: CGColor,
        fillColor: CGColor
    ) {
        ctx.saveGState()
        defer { ctx.restoreGState() }

        let r = rect.height * 0.5
        let trackPath = CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
        ctx.addPath(trackPath)
        ctx.setFillColor(trackColor)
        ctx.fillPath()

        let fillW = max(rect.height, rect.width * max(0, min(1, progress)))
        let fillRect = CGRect(x: rect.minX, y: rect.minY, width: fillW, height: rect.height)
        let fillPath = CGPath(roundedRect: fillRect, cornerWidth: r, cornerHeight: r, transform: nil)
        ctx.addPath(fillPath)
        ctx.setFillColor(fillColor)
        ctx.fillPath()
    }

    private static func drawWrappedText(
        in ctx: CGContext,
        text: String,
        rect: CGRect,
        fontSize: CGFloat,
        isMonospace: Bool,
        isSerif: Bool,
        color: CGColor,
        lineSpacing: CGFloat
    ) {
        let sanitized = SocialTypographyGuard.applyCJKLineBreakPolish(
            SocialTextSanitizer.cleanInlineForCard(text)
        )
        let displayText = sanitized.isEmpty ? text : sanitized

        let fontName: CFString
        if isMonospace {
            fontName = "Menlo-Bold" as CFString
        } else if isSerif {
            fontName = "Songti SC" as CFString
        } else {
            fontName = "PingFangSC-Semibold" as CFString
        }

        // 依据 CoreText 实际排版框高自适应微缩字号，彻底防止超长字幕在 1:1 / 3:4 / 9:16 帧中被底部截断
        var resolvedFontSize = max(10, fontSize)
        var resolvedLineSpacing = lineSpacing
        let minFontSize = max(11, fontSize * 0.56)

        func makeFramesetter(size: CGFloat, spacing: CGFloat) -> CTFramesetter {
            let font = CTFontCreateWithName(fontName, size, nil)
            var sp = spacing
            let paragraphStyle = withUnsafePointer(to: &sp) { ptr -> CTParagraphStyle in
                var setting = CTParagraphStyleSetting(
                    spec: .lineSpacingAdjustment,
                    valueSize: MemoryLayout<CGFloat>.size,
                    value: ptr
                )
                return CTParagraphStyleCreate(&setting, 1)
            }
            let attributes: [CFString: Any] = [
                kCTFontAttributeName: font,
                kCTForegroundColorAttributeName: color,
                kCTParagraphStyleAttributeName: paragraphStyle
            ]
            let attrStr = CFAttributedStringCreate(kCFAllocatorDefault, displayText as CFString, attributes as CFDictionary)!
            return CTFramesetterCreateWithAttributedString(attrStr)
        }

        var framesetter = makeFramesetter(size: resolvedFontSize, spacing: resolvedLineSpacing)
        if rect.height > 0 && rect.width > 0 {
            let constraint = CGSize(width: rect.width, height: CGFloat.greatestFiniteMagnitude)
            var suggested = CTFramesetterSuggestFrameSizeWithConstraints(
                framesetter,
                CFRange(location: 0, length: 0),
                nil,
                constraint,
                nil
            )
            while suggested.height > rect.height && resolvedFontSize > minFontSize {
                resolvedFontSize = max(minFontSize, resolvedFontSize - max(2.0, fontSize * 0.08))
                resolvedLineSpacing = max(2.0, lineSpacing * (resolvedFontSize / max(1, fontSize)))
                framesetter = makeFramesetter(size: resolvedFontSize, spacing: resolvedLineSpacing)
                suggested = CTFramesetterSuggestFrameSizeWithConstraints(
                    framesetter,
                    CFRange(location: 0, length: 0),
                    nil,
                    constraint,
                    nil
                )
            }
        }

        let path = CGPath(rect: rect, transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)

        ctx.saveGState()
        ctx.textMatrix = .identity
        CTFrameDraw(frame, ctx)
        ctx.restoreGState()
    }

    private static func activeSubtitle(
        at time: Double,
        in subtitles: [SocialAudiogramSubtitleSegment]
    ) -> SocialAudiogramSubtitleSegment? {
        guard !subtitles.isEmpty else { return nil }
        if let exact = subtitles.first(where: { time >= $0.startTime && time <= $0.endTime }) {
            return exact
        }
        return subtitles.last(where: { time >= $0.startTime }) ?? subtitles.first
    }
}
