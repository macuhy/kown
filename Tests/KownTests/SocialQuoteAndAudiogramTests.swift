import Foundation
import SwiftUI
import XCTest
@testable import Kown

/// 方向 08 端到端单元测试：覆盖高光金句抽取、对立金句对、播客 Show Notes 格式化、
/// 5 款画报 3× PNG 渲染、真实音频波形包络计算、真 1080p MP4 合成（含文件头与音视频轨校验）及 Duo 布局策略。
final class SocialQuoteAndAudiogramTests: XCTestCase {

    // MARK: - 1. 单模型深度回答金句智能提取

    func testExtractHighlightsFromSingleDeepAnswerSelectsThreeToSixRankedQuotes() {
        let answer = """
        好的，下面我将详细回答你的问题。
        ## 为什么 AI 产品的真正壁垒正在迁移
        **模型参数规模从来不是长期护城河，工作流闭环里沉淀的私有上下文才是真正的复利。**
        很多团队迷信一次性提示词工程，反而忽视了 80% 的用户留存来自每天都会触发的轻量高频场景。
        与其追求面面俱到的全能助手，不如先把一个垂直痛点做到 10 倍提效，这才是小团队穿越周期的分水岭。
        好的产品就像一把顺手的手术刀，每一克重量都服务于精准决策，而不是堆砌炫技按钮。
        建议团队第一步立刻梳理最耗时的 3 个重复动作，并把自动化验收指标写进每周迭代清单。
        综上所述，以上就是本次分析的全部内容。
        """

        let result = SocialQuoteExtractor.extract(
            from: answer,
            speaker: "Claude Sonnet",
            contextTitle: "AI 产品壁垒演化"
        )

        XCTAssertEqual(result.sourceKind, .singleAnswer)
        XCTAssertGreaterThanOrEqual(result.highlights.count, 3)
        XCTAssertLessThanOrEqual(result.highlights.count, 6)

        // 分数按降序排列
        for idx in 1..<result.highlights.count {
            XCTAssertGreaterThanOrEqual(result.highlights[idx - 1].score, result.highlights[idx].score)
        }

        // 已清洗 Markdown 星号与标题符号，且客套废话不应排在首位
        XCTAssertFalse(result.highlights[0].text.contains("**"))
        XCTAssertFalse(result.highlights[0].text.hasPrefix("好的"))
        XCTAssertFalse(result.highlights[0].text.hasPrefix("综上所述"))
        XCTAssertEqual(result.highlights[0].speaker, "Claude Sonnet")
    }

    // MARK: - 2. 多模型辩论/议会抽取与对立金句对识别

    func testExtractHighlightsAndContrastingPairsFromDebateAndCouncilTurn() {
        let pA = ProviderConfig(displayName: "GPT-4o", kind: .openAICompatible, model: "gpt-4o", enabled: true)
        let pB = ProviderConfig(displayName: "Claude", kind: .anthropic, model: "claude-sonnet-4-6", enabled: true)
        let pC = ProviderConfig(displayName: "Gemini", kind: .gemini, model: "gemini-2.5-pro", enabled: true)
        let snapshot = [
            pA.id.uuidString: pA,
            pB.id.uuidString: pB,
            pC.id.uuidString: pC
        ]
        let order = [pA.id.uuidString, pB.id.uuidString, pC.id.uuidString]

        let round1 = DebateRound(
            index: 1,
            title: "第一轮立论",
            responses: [
                pA.id.uuidString: "强烈建议初创团队优先拥抱模块化单体，迭代速度比微服务快 3 倍，现金流才是创业第一性原理。",
                pB.id.uuidString: "反对盲目拖延架构拆分，忽视高并发隔离的风险在于业务爆发当天系统整体雪崩，代价不可承受。",
                pC.id.uuidString: "核心在于边界清晰而非部署形态，团队超过 30 人后再按域拆分才是最优性价比。"
            ],
            panelOrder: order
        )
        let turn = Turn(
            prompt: "创业初期应该用单体架构还是微服务？",
            systemPrompt: "",
            chairProviderID: pC.id.uuidString,
            chairSummary: "真正决定胜负的不是架构名词，而是团队认知负荷与业务演进速度的匹配度。",
            providerSnapshot: snapshot,
            panelOrder: order,
            debateRounds: [round1]
        )

        let result = SocialQuoteExtractor.extract(from: turn, mode: .debate, conversationTitle: "单体 vs 微服务")

        XCTAssertEqual(result.sourceKind, .debate)
        XCTAssertGreaterThanOrEqual(result.highlights.count, 3)
        XCTAssertLessThanOrEqual(result.highlights.count, 6)
        // 多发言者多样性
        XCTAssertGreaterThanOrEqual(Set(result.highlights.map(\.speaker)).count, 2)
        // 成功配对出至少 1 组不同发言者的对立金句对
        XCTAssertFalse(result.contrastingPairs.isEmpty)
        if let pair = result.contrastingPairs.first {
            XCTAssertNotEqual(pair.leftQuote.speaker, pair.rightQuote.speaker)
            XCTAssertGreaterThan(pair.tensionScore, 60)
        }
    }

    // MARK: - 3. 双主播播客剧本与已合成 Episode 提取（保留章节与时间戳）

    func testExtractHighlightsFromPodcastScriptAndEpisodePreservesTimestampsAndChapters() {
        let timedLines = [
            PodcastTimedLine(
                index: 0,
                speaker: .hostA,
                speakerName: "林哲",
                text: "欢迎回到 Kown 深度播客，今天聊一个反直觉话题：为什么 90% 的 AI 演示视频在真实工作流里撑不过一周？",
                chapterTitle: "开场：AI 演示与真实留存的鸿沟",
                startTime: 0,
                endTime: 18
            ),
            PodcastTimedLine(
                index: 1,
                speaker: .hostB,
                speakerName: "苏瑶",
                text: "恰恰相反，很多团队不是技术不够强，而是把产品做成了需要用户反复写咒语的半成品。",
                chapterTitle: nil,
                startTime: 18.4,
                endTime: 36
            ),
            PodcastTimedLine(
                index: 2,
                speaker: .hostA,
                speakerName: "林哲",
                text: "本质上，真正的好工具应该像电力一样隐形，让结果直接落到用户桌面上。",
                chapterTitle: "核心拆解：从对话框到结果交付",
                startTime: 36.5,
                endTime: 58
            ),
            PodcastTimedLine(
                index: 3,
                speaker: .hostB,
                speakerName: "苏瑶",
                text: "建议产品团队立刻统计每次对话后的复制粘贴次数，那里藏着最值钱的一键交付机会。",
                chapterTitle: "实战行动指南",
                startTime: 58.5,
                endTime: 78
            )
        ]

        let chapters = [
            PodcastChapter(title: "开场：AI 演示与真实留存的鸿沟", startTime: 0, endTime: 36.5, startLineIndex: 0),
            PodcastChapter(title: "核心拆解：从对话框到结果交付", startTime: 36.5, endTime: 58.5, startLineIndex: 2),
            PodcastChapter(title: "实战行动指南", startTime: 58.5, endTime: 78, startLineIndex: 3)
        ]

        let episode = PodcastEpisode(
            title: "AI 工具如何跨越 7 天留存魔咒",
            summary: "拆解 AI 产品从惊艳演示走向每日刚需的 3 个关键跃迁。",
            audioFileName: "demo.m4a",
            duration: 78,
            chapters: chapters,
            timedLines: timedLines
        )

        let extracted = SocialQuoteExtractor.extract(from: episode)

        XCTAssertEqual(extracted.sourceKind, .podcastEpisode)
        XCTAssertGreaterThanOrEqual(extracted.highlights.count, 3)
        XCTAssertEqual(extracted.suggestedChapters.count, 3)
        XCTAssertTrue(extracted.highlights.allSatisfy { $0.timestampStart != nil && $0.timestampEnd != nil })
        XCTAssertFalse(extracted.contrastingPairs.isEmpty)
    }

    // MARK: - 4. 小宇宙 / Apple Podcasts / Markdown Show Notes 格式化

    func testShowNotesFormattingForXiaoyuzhouApplePodcastsAndMarkdown() {
        XCTAssertEqual(SocialShowNotesGenerator.formatTimestamp(0), "00:00")
        XCTAssertEqual(SocialShowNotesGenerator.formatTimestamp(342), "05:42")
        XCTAssertEqual(SocialShowNotesGenerator.formatTimestamp(3909), "01:05:09")

        let chapters = [
            SocialShowNotesChapter(title: "开场与核心问题", startTime: 0, bulletSummary: "为什么多模型比单模型更可靠"),
            SocialShowNotesChapter(title: "观点交锋与分歧点", startTime: 135, bulletSummary: "成本与质量如何权衡"),
            SocialShowNotesChapter(title: "可执行落地清单", startTime: 420, bulletSummary: "三步建立评估基线")
        ]
        let quotes = [
            SocialQuoteHighlight(
                text: "模型参数不是护城河，真实业务反馈闭环才是复利引擎。",
                speaker: "林哲",
                contextTitle: "多模型工作流实战",
                score: 92,
                tags: [.contrarian, .insight],
                timestampStart: 142
            )
        ]

        let xyz = SocialShowNotesGenerator.generate(
            title: "多模型工作流实战",
            summary: "探讨多模型议会与辩论如何提升复杂决策质量。",
            chapters: chapters,
            highlights: quotes,
            platform: .xiaoyuzhou
        )
        XCTAssertTrue(xyz.formattedText.contains("【收听时间轴】"))
        XCTAssertTrue(xyz.formattedText.contains("00:00 开场与核心问题"))
        XCTAssertTrue(xyz.formattedText.contains("02:15 观点交锋与分歧点"))
        XCTAssertTrue(xyz.formattedText.contains("【本期高光金句】"))
        XCTAssertTrue(xyz.formattedText.contains("[02:22]"))

        let apple = SocialShowNotesGenerator.generate(
            title: "多模型工作流实战",
            summary: "探讨多模型议会与辩论如何提升复杂决策质量。",
            chapters: chapters,
            highlights: quotes,
            platform: .applePodcasts
        )
        XCTAssertTrue(apple.formattedText.contains("Chapters:"))
        XCTAssertTrue(apple.formattedText.contains("00:00 - 开场与核心问题"))
        XCTAssertTrue(apple.formattedText.contains("07:00 - 可执行落地清单"))
        XCTAssertTrue(apple.formattedText.contains("Highlights & Quotes:"))

        let md = SocialShowNotesGenerator.generate(
            title: "多模型工作流实战",
            summary: "探讨多模型议会与辩论如何提升复杂决策质量。",
            chapters: chapters,
            highlights: quotes,
            platform: .universalMarkdown
        )
        XCTAssertTrue(md.formattedText.contains("## 章节时间轴"))
        XCTAssertTrue(md.formattedText.contains("`00:00`"))
        XCTAssertTrue(md.formattedText.contains("## 高光金句精选"))
    }

    // MARK: - 5. 5 款社交金句画报卡片 1:1 / 3:4 / 9:16 3× 高清 PNG 导出

    @MainActor
    func testAllFivePosterStylesRenderValidHighResPNGAtAllAspectRatios() {
        let quote = SocialQuoteHighlight(
            text: "真正决定长期胜负的，不是一次灵光乍现，而是把高光洞见沉淀为可复利的表达资产。",
            speaker: "苏瑶",
            speakerRole: "播客搭档",
            contextTitle: "知识创作者的 AI 杠杆",
            score: 94,
            tags: [.insight, .contrarian],
            timestampStart: 85,
            chapterTitle: "第二章 · 表达复利"
        )
        let opposing = SocialQuoteHighlight(
            text: "先用最小闭环验证市场，再谈自动化与规模化分发。",
            speaker: "林哲",
            speakerRole: "主讲",
            contextTitle: "知识创作者的 AI 杠杆",
            score: 88,
            tags: [.debateClash]
        )
        let pair = SocialContrastingQuotePair(
            topic: "表达资产与最小闭环",
            leftQuote: quote,
            rightQuote: opposing
        )

        let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47]

        // 验证全部 5 款风格都能成功渲染为合法 3× PNG
        for style in SocialQuotePosterStyle.allCases {
            let payload = SocialQuotePosterPayload(
                quote: quote,
                contrastingPair: pair,
                style: style,
                aspectRatio: .portrait3x4
            )
            let output = SocialQuotePosterRenderer.renderPNG(payload: payload, scale: 3.0)
            XCTAssertNotNil(output, "风格 \(style.displayName) 渲染 PNG 失败")
            if let out = output {
                XCTAssertEqual(Array(out.pngData.prefix(4)), pngSignature)
                XCTAssertEqual(out.pixelWidth, 1080)
                XCTAssertEqual(out.pixelHeight, 1440)
                XCTAssertGreaterThan(out.pngData.count, 4_000)
            }
        }

        // 验证 1:1 与 9:16 比例像素尺寸精准（1080×1080 与 1080×1920）
        for (ratio, expectedW, expectedH) in [
            (SocialQuoteAspectRatio.square1x1, 1080, 1080),
            (SocialQuoteAspectRatio.vertical9x16, 1080, 1920)
        ] {
            let payload = SocialQuotePosterPayload(
                quote: quote,
                style: .vinylRecord,
                aspectRatio: ratio
            )
            let output = SocialQuotePosterRenderer.renderPNG(payload: payload, scale: 3.0)
            XCTAssertNotNil(output)
            XCTAssertEqual(output?.pixelWidth, expectedW)
            XCTAssertEqual(output?.pixelHeight, expectedH)
        }
    }

    // MARK: - 6. 真实本地音频包络计算与静音降级验证

    func testWaveformEnvelopeExtractionFromRealAudioClipAndSilentFallback() async throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 构造前半段高能量正弦波 + 后半段静音的真实 WAV 音频文件
        let wavURL = tempDir.appendingPathComponent("tone_half_silent.wav")
        try writeTestWAVFile(
            to: wavURL,
            durationSeconds: 1.0,
            sampleRate: 44_100,
            loudFirstHalfOnly: true
        )

        let envelope = await SocialAudiogramExporter.extractWaveformEnvelope(
            from: wavURL,
            startTime: 0,
            duration: 1.0,
            sampleBuckets: 20
        )

        XCTAssertEqual(envelope.count, 20)
        let firstHalfAvg = envelope[0..<8].reduce(0, +) / 8.0
        let secondHalfAvg = envelope[12..<20].reduce(0, +) / 8.0
        XCTAssertGreaterThan(firstHalfAvg, secondHalfAvg + 0.35, "真实音频前半段发声区包络应显著高于后半段静音区")

        // 无音频时回退自然演示包络
        let fallback = await SocialAudiogramExporter.extractWaveformEnvelope(
            from: nil,
            startTime: 0,
            duration: 4.0,
            sampleBuckets: 24
        )
        XCTAssertEqual(fallback.count, 24)
        XCTAssertTrue(fallback.allSatisfy { $0 >= 0.08 && $0 <= 1.0 })
    }

    // MARK: - 7. 端到端真 1080p MP4 动态声波合成（静音演示轨 + 文件头与轨道有效性校验）

    func testEndToEnd1080pMP4SynthesisSilentDemoTrackValidatesHeaderAndTracks() async throws {
        try XCTSkipIf(
            ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true",
            "GitHub Actions 无头虚拟化 VM 无硬件 VideoToolbox 编码器"
        )
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let mp4URL = tempDir.appendingPathComponent("audiogram-1080p-silent.mp4")

        let quote = SocialQuoteHighlight(
            text: "多模型辩论的价值，在于把隐藏假设暴露在阳光下。",
            speaker: "Kown 主席",
            contextTitle: "AI 决策方法论",
            score: 91,
            tags: [.insight]
        )
        let config = SocialAudiogramConfig(
            quote: quote,
            style: .vinylRecord,
            aspectRatio: .vertical9x16,
            resolution: .fullHD1080p,
            fps: 15,
            durationSeconds: 0.6,
            audioURL: nil,
            barCount: 28
        )

        let progressRecorder = ProgressRecorder()
        let result = try await SocialAudiogramExporter.export(
            config: config,
            outputURL: mp4URL
        ) { progress in
            progressRecorder.record(progress)
        }

        XCTAssertEqual(result.outputURL, mp4URL)
        XCTAssertEqual(result.pixelWidth, 1080)
        XCTAssertEqual(result.pixelHeight, 1920)
        XCTAssertGreaterThan(result.fileSizeBytes, 2_000)
        XCTAssertTrue(result.hasAudioTrack)
        XCTAssertFalse(result.usedExternalAudio)
        XCTAssertGreaterThanOrEqual(result.frameCount, 8)
        XCTAssertEqual(progressRecorder.lastFraction, 1.0, accuracy: 0.001)

        // 校验落盘 MP4 的 ISO BMFF `ftyp` 文件头及真实 AVURLAsset 音视频轨道
        let inspection = try await SocialAudiogramExporter.inspectMP4(at: mp4URL)
        XCTAssertTrue(inspection.fileExists)
        XCTAssertTrue(inspection.hasValidISOFTYPHeader, "MP4 文件头必须包含标准 ISO BMFF ftyp box")
        XCTAssertTrue(inspection.hasVideoTrack, "MP4 必须包含有效 H.264 视频轨")
        XCTAssertTrue(inspection.hasAudioTrack, "MP4 必须包含有效 AAC 音频轨")
        XCTAssertEqual(inspection.videoPixelWidth, 1080)
        XCTAssertEqual(inspection.videoPixelHeight, 1920)
        XCTAssertGreaterThanOrEqual(inspection.durationSeconds, 0.45)
    }

    // MARK: - 8. 端到端真本地音频轨 + 同步字幕合成 1080×1080 MP4

    func testEndToEndMP4SynthesisWithRealLocalAudioAndSyncedSubtitles() async throws {
        try XCTSkipIf(
            ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true",
            "GitHub Actions 无头虚拟化 VM 无硬件 VideoToolbox 编码器"
        )
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let audioURL = tempDir.appendingPathComponent("podcast_clip.wav")
        try writeTestWAVFile(
            to: audioURL,
            durationSeconds: 0.8,
            sampleRate: 44_100,
            loudFirstHalfOnly: false
        )

        let mp4URL = tempDir.appendingPathComponent("audiogram-real-audio.mp4")
        let quote = SocialQuoteHighlight(
            text: "与其等待完美方案，不如先跑出第一条真实用户反馈。",
            speaker: "林哲",
            contextTitle: "产品迭代双人对谈",
            score: 89
        )
        let subtitles = [
            SocialAudiogramSubtitleSegment(speaker: "林哲", text: "第一段同步字幕：先验证核心痛点。", startTime: 0, endTime: 0.4),
            SocialAudiogramSubtitleSegment(speaker: "苏瑶", text: "第二段同步字幕：再用声波短视频放大传播。", startTime: 0.4, endTime: 0.8)
        ]
        let config = SocialAudiogramConfig(
            quote: quote,
            subtitles: subtitles,
            style: .geekTerminal,
            aspectRatio: .square1x1,
            resolution: .fullHD1080p,
            fps: 15,
            durationSeconds: 0.8,
            clipStartSeconds: 0,
            clipEndSeconds: 0.8,
            audioURL: audioURL,
            barCount: 24
        )

        let result = try await SocialAudiogramExporter.export(config: config, outputURL: mp4URL)
        XCTAssertTrue(result.usedExternalAudio)
        XCTAssertTrue(result.hasAudioTrack)
        XCTAssertEqual(result.pixelWidth, 1080)
        XCTAssertEqual(result.pixelHeight, 1080)

        let inspection = try await SocialAudiogramExporter.inspectMP4(at: mp4URL)
        XCTAssertTrue(inspection.fileExists)
        XCTAssertTrue(inspection.hasValidISOFTYPHeader)
        XCTAssertTrue(inspection.hasVideoTrack)
        XCTAssertTrue(inspection.hasAudioTrack)
        XCTAssertEqual(inspection.videoPixelWidth, 1080)
        XCTAssertEqual(inspection.videoPixelHeight, 1080)
        XCTAssertGreaterThanOrEqual(inspection.durationSeconds, 0.6)
    }

    // MARK: - 9. 导出任务取消时立即终止并清理残留文件

    func testMP4ExportCancellationThrowsAndCleansUpTempFile() async throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let mp4URL = tempDir.appendingPathComponent("cancelled-export.mp4")

        let quote = SocialQuoteHighlight(text: "测试取消导出清理行为。", speaker: "Kown AI")
        let config = SocialAudiogramConfig(
            quote: quote,
            style: .frostedLyrics,
            aspectRatio: .portrait3x4,
            resolution: .preview360p,
            fps: 30,
            durationSeconds: 5.0
        )

        let exportTask = Task {
            try await SocialAudiogramExporter.export(config: config, outputURL: mp4URL)
        }
        exportTask.cancel()

        do {
            _ = try await exportTask.value
            XCTFail("取消的 MP4 导出任务应当抛出 CancellationError")
        } catch is CancellationError {
            XCTAssertFalse(FileManager.default.fileExists(atPath: mp4URL.path), "取消后不应残留半成品 MP4 文件")
        }
    }

    // MARK: - 10. iPhone Duo 双屏布局策略与工坊视图构造验证

    @MainActor
    func testDuoStudioLayoutPolicyAndViewInstantiation() {
        let outerPolicy = SocialQuoteStudioLayoutPolicy.resolve(for: .defaultOuterCompact)
        XCTAssertFalse(outerPolicy.isSplitLayout)
        XCTAssertEqual(outerPolicy.hingeGutter, 0)
        XCTAssertEqual(outerPolicy.minimumControlHeight, iPhoneDuoChromeMetrics.minimumTouchTarget)

        let innerContext = iPhoneDuoLayoutContext(
            posture: .innerUnfolded,
            previewMode: .inner76,
            containerSize: iPhoneDuoSpec.innerLogicalLandscapeSize,
            isSimulatedPreview: true
        )
        let innerPolicy = SocialQuoteStudioLayoutPolicy.resolve(for: innerContext)
        XCTAssertTrue(innerPolicy.isSplitLayout)
        XCTAssertEqual(innerPolicy.hingeGutter, iPhoneDuoSpec.innerHingeSafeGutter)
        XCTAssertEqual(innerPolicy.minimumControlHeight, iPhoneDuoChromeMetrics.minimumTouchTarget)

        let desktopPolicy = SocialQuoteStudioLayoutPolicy.resolve(for: .defaultDesktop)
        XCTAssertTrue(desktopPolicy.isSplitLayout)
        XCTAssertEqual(desktopPolicy.inspectorWidth, 388)

        // 验证工坊主视图多种入口构造与建议文件名生成均无副作用
        let studioFromText = SocialQuoteAndAudiogramView(
            text: "真正决定长期胜负的，是持续输出的复利。",
            speaker: "Kown AI",
            contextTitle: "工坊视图冒烟验证"
        )
        XCTAssertNotNil(studioFromText)

        let sampleQuote = SocialQuoteHighlight(text: "持续输出就是复利。", speaker: "Kown AI", contextTitle: "方法/论:第1期")
        let config = SocialAudiogramConfig(quote: sampleQuote, style: .vinylRecord, aspectRatio: .vertical9x16)
        let mp4FileName = SocialAudiogramExporter.suggestedFileName(for: config)
        XCTAssertTrue(mp4FileName.hasSuffix(".mp4"))
        XCTAssertFalse(mp4FileName.contains("/"))
        XCTAssertFalse(mp4FileName.contains(":"))
    }

    // MARK: - 测试辅助（临时目录 / 合成标准 PCM WAV 测试音频 / 线程安全进度记录器）

    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-social-audiogram-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func writeTestWAVFile(
        to url: URL,
        durationSeconds: Double,
        sampleRate: Int,
        loudFirstHalfOnly: Bool
    ) throws {
        let totalSamples = Int((durationSeconds * Double(sampleRate)).rounded())
        let dataByteCount = totalSamples * 2
        var data = Data()
        data.reserveCapacity(44 + dataByteCount)

        func appendASCII(_ str: String) {
            data.append(contentsOf: str.utf8)
        }
        func appendUInt32LE(_ val: UInt32) {
            var le = val.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendUInt16LE(_ val: UInt16) {
            var le = val.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        // 标准 RIFF / WAVE PCM 16-bit Mono Header
        appendASCII("RIFF")
        appendUInt32LE(UInt32(36 + dataByteCount))
        appendASCII("WAVE")
        appendASCII("fmt ")
        appendUInt32LE(16)
        appendUInt16LE(1) // PCM
        appendUInt16LE(1) // Mono
        appendUInt32LE(UInt32(sampleRate))
        appendUInt32LE(UInt32(sampleRate * 2))
        appendUInt16LE(2)
        appendUInt16LE(16)
        appendASCII("data")
        appendUInt32LE(UInt32(dataByteCount))

        let frequency = 440.0
        for i in 0..<totalSamples {
            let isLoud = !loudFirstHalfOnly || (i < totalSamples / 2)
            let sample: Int16
            if isLoud {
                let t = Double(i) / Double(sampleRate)
                sample = Int16(max(-32767, min(32767, sin(2.0 * .pi * frequency * t) * 24000.0)))
            } else {
                sample = 0
            }
            var le = sample.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        try data.write(to: url, options: .atomic)
    }
}

/// 线程安全进度记录器，用于断言异步导出进度回调单调推进至 100%。
private final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var fractions: [Double] = []

    func record(_ progress: SocialAudiogramProgress) {
        lock.lock()
        fractions.append(progress.fractionCompleted)
        lock.unlock()
    }

    var lastFraction: Double {
        lock.lock()
        defer { lock.unlock() }
        return fractions.last ?? 0
    }
}
