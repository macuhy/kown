import Foundation
import SwiftUI
import XCTest
@testable import Kown

/// 覆盖方向 04：短视频分镜工程模型、中英文精准口播语速时长测算、多模型分歧转爆款脚本（启发式 + 流式大模型精编）、
/// 剪映/Premiere 标准 SRT & WebVTT 时间轴字幕导出、呼吸短句 ≤14 汉字断行、iPhone Duo 24pt 双屏折痕提词器布局与 MD+SRT 双导出全链路。
@MainActor
final class ShortVideoTeleprompterTests: XCTestCase {

    // MARK: - 测试夹具

    private func makeFourModelClashTurn() -> Turn {
        let pA = ProviderConfig(displayName: "OpenAI", kind: .openAICompatible, model: "gpt-4o", enabled: true)
        let pB = ProviderConfig(displayName: "Anthropic", kind: .anthropic, model: "claude-sonnet-4-6", enabled: true)
        let pC = ProviderConfig(displayName: "Google Gemini", kind: .gemini, model: "gemini-2.5-pro", enabled: true)
        let pD = ProviderConfig(displayName: "DeepSeek", kind: .openAICompatible, model: "deepseek-chat", enabled: true)

        let configs = [pA, pB, pC, pD]
        let snapshot = Dictionary(uniqueKeysWithValues: configs.map { ($0.id.uuidString, $0) })
        let order = configs.map { $0.id.uuidString }

        return Turn(
            prompt: "隔夜米饭常温放了一晚，彻底加热后还能吃吗？",
            systemPrompt: "",
            responses: [
                pA.id.uuidString: "不能。常温超过 2 小时蜡样芽孢杆菌就可能大量繁殖并产生耐热毒素，重新加热也去不掉。",
                pB.id.uuidString: "不能吃。即便闻着没酸味，呕吐毒素在 100°C 煮沸下仍然稳定，为了几块钱冒食物中毒风险不值当。",
                pC.id.uuidString: "不建议吃。米饭淀粉高、水分足，是细菌温床，正确做法是做完 2 小时内分装冷藏。",
                pD.id.uuidString: "能吃，但前提是室内温度很低且未变质，回锅彻底高温翻炒热透通常问题不大。"
            ],
            chairSummary: "安全底线优先：常温放置一整晚的米饭存在耐热毒素风险，加热无法消除，直接倒掉最稳妥。",
            providerSnapshot: snapshot,
            panelOrder: order,
            consensusAnalysis: ConsensusAnalysis(
                agreements: ["米饭最好在出锅 2 小时内及时冷藏保存"],
                disagreements: ["充分高温加热能否彻底消除常温隔夜米饭的风险"],
                agreementScore: 72,
                disagreementPoints: [
                    ConsensusDisagreement(point: "彻底加热能否去除耐热毒素")
                ]
            )
        )
    }

    private struct MockStreamingLLMClient: LLMClient {
        let chunks: [String]

        func stream(
            prompt: String,
            options: ChatOptions,
            config: ProviderConfig,
            apiKey: String
        ) -> AsyncThrowingStream<LLMStreamChunk, Error> {
            let parts = chunks
            return AsyncThrowingStream { continuation in
                for part in parts {
                    continuation.yield(.text(part))
                }
                continuation.finish()
            }
        }
    }

    // MARK: - 1. 四档模板与默认平台规格校验

    func testFourTemplatesCoverAllTargetDurationsAndDefaultPaces() {
        XCTAssertEqual(ShortVideoTemplate.allCases.count, 4)
        XCTAssertEqual(ShortVideoTemplate.burst15s.targetDurationSeconds, 15)
        XCTAssertEqual(ShortVideoTemplate.tips45s.targetDurationSeconds, 45)
        XCTAssertEqual(ShortVideoTemplate.deepReview90s.targetDurationSeconds, 90)
        XCTAssertEqual(ShortVideoTemplate.bilibiliKnowledge3Min.targetDurationSeconds, 180)
        XCTAssertEqual(ShortVideoTemplate.bilibiliKnowledge3Min.defaultPlatform, .bilibili)

        // 15s 爆点默认语速应快于 3min 知识区深讲语速
        XCTAssertGreaterThan(
            ShortVideoTemplate.burst15s.defaultSpeechPace.chineseCharsPerMinute,
            ShortVideoTemplate.bilibiliKnowledge3Min.defaultSpeechPace.chineseCharsPerMinute
        )
    }

    // MARK: - 2. 中英文精准口播语速时长测算器

    func testBilingualSpeechDurationEstimatorAccuracyAndMonotonicity() {
        let standardPace = SpeechPaceProfile(chineseCharsPerMinute: 240, englishWordsPerMinute: 120)

        // 纯中文 24 字 @ 240 字/分 = 恰好 6.0 秒（无句中停顿标点）
        let zhMetrics = SpeechDurationEstimator.analyze("这是一个专门用来校验精准语速测算器的标准中文测试句子", pace: standardPace)
        XCTAssertEqual(zhMetrics.chineseCharCount, 26)
        XCTAssertEqual(zhMetrics.englishWordCount, 0)
        XCTAssertEqual(zhMetrics.speakingSeconds, 6.5, accuracy: 0.01)

        // 纯英文 12 词 @ 120 WPM = 恰好 6.0 秒
        let enMetrics = SpeechDurationEstimator.analyze(
            "One two three four five six seven eight nine ten eleven twelve",
            pace: standardPace
        )
        XCTAssertEqual(enMetrics.chineseCharCount, 0)
        XCTAssertEqual(enMetrics.englishWordCount, 12)
        XCTAssertEqual(enMetrics.speakingSeconds, 6.0, accuracy: 0.01)

        // 中英数字混排（包含标点停顿）：验证同时统计汉字、英文词、数字与停顿
        let mixed = "我用 GPT-4o 和 Claude 实测了 100 次，结果误差只有 0.5%！你敢信吗？"
        let mixedMetrics = SpeechDurationEstimator.analyze(mixed, pace: .standard)
        XCTAssertGreaterThan(mixedMetrics.chineseCharCount, 15)
        XCTAssertGreaterThanOrEqual(mixedMetrics.englishWordCount, 2)
        XCTAssertGreaterThanOrEqual(mixedMetrics.numericTokenCount, 2)
        XCTAssertGreaterThan(mixedMetrics.pauseSeconds, 0)
        XCTAssertEqual(
            mixedMetrics.totalSeconds,
            SpeechDurationEstimator.roundToMilliseconds(mixedMetrics.speakingSeconds + mixedMetrics.pauseSeconds),
            accuracy: 0.002
        )

        // 语速越快，测算总时长必须严格单调递减
        let slow = SpeechDurationEstimator.estimateSeconds(for: mixed, pace: .calm)
        let normal = SpeechDurationEstimator.estimateSeconds(for: mixed, pace: .standard)
        let fast = SpeechDurationEstimator.estimateSeconds(for: mixed, pace: .brisk)
        XCTAssertGreaterThan(slow, normal)
        XCTAssertGreaterThan(normal, fast)
    }

    // MARK: - 3. 分镜时间轴顺序重算与手动锁定秒数

    func testTimelineRecalculationMaintainsSequentialBoundsAndLockedDuration() {
        let shots = [
            ShortVideoShot(role: .hook, spokenLine: "别再盲目听信单一模型了！", pauseAfterSeconds: 0.25, lockedDurationSeconds: 3.2),
            ShortVideoShot(role: .clash, spokenLine: "多家模型在同一问题上经常给出完全相反的判断，我们必须交叉验证。", pauseAfterSeconds: 0.30),
            ShortVideoShot(role: .takeaway, spokenLine: "记住一句话：看分歧比看结论更重要。", pauseAfterSeconds: 0.25)
        ]

        let computed = SpeechDurationEstimator.recalculateTimeline(shots: shots, pace: .standard)
        XCTAssertEqual(computed.count, 3)
        XCTAssertEqual(computed[0].index, 1)
        XCTAssertEqual(computed[0].startSeconds, 0.0, accuracy: 0.001)
        XCTAssertEqual(computed[0].endSeconds, 3.2, accuracy: 0.001)

        // 第二镜应紧跟第一镜结束 + 0.25s 气口
        XCTAssertEqual(computed[1].startSeconds, 3.45, accuracy: 0.001)
        XCTAssertGreaterThan(computed[1].endSeconds, computed[1].startSeconds)

        // 第三镜应紧跟第二镜结束 + 0.30s 气口
        XCTAssertEqual(computed[2].startSeconds, computed[1].endSeconds + 0.30, accuracy: 0.001)
        XCTAssertGreaterThan(computed[2].endSeconds, computed[2].startSeconds)
    }

    // MARK: - 4. 多模型分歧 Turn 秒转高完播率分镜脚本

    func testInstantHeuristicConversionFromMultiModelDivergenceTurn() {
        let turn = makeFourModelClashTurn()
        let source = ShortVideoSourceInput.from(turn: turn, mode: .council)

        XCTAssertTrue(source.hasMultiModelClash)
        XCTAssertEqual(source.viewpoints.count, 4)

        let project = ShortVideoScriptService.generateInstant(
            from: source,
            template: .tips45s,
            platform: .douyin
        )

        // 必须包含 3 个封面大字方案、黄金前 3 秒钩子、开场→交锋→一句话结论弧线
        XCTAssertEqual(project.coverHeadlines.count, 3)
        XCTAssertFalse(project.openingHook.spokenLine.isEmpty)
        XCTAssertEqual(project.shots.first?.role, .hook)
        XCTAssertTrue(project.shots.contains(where: { $0.role == .clash }))
        XCTAssertTrue(project.shots.contains(where: { $0.role == .takeaway }))
        XCTAssertGreaterThan(project.totalDurationSeconds, 10)

        // 所有分镜严格递增且零重叠
        for idx in 1..<project.shots.count {
            XCTAssertGreaterThanOrEqual(project.shots[idx].startSeconds, project.shots[idx - 1].endSeconds)
        }
    }

    // MARK: - 5. 单条回答适配四档模板（15s / 45s / 90s / 3min）

    func testSingleAnswerAdaptsShotDensityAcrossFourTemplates() {
        let answer = """
        **为什么很多人学 Swift 并发总是写错？**
        1. 第一，误以为加了 async 就一定跑在后台线程，实际上 @MainActor 隔离会保底回到主线程。
        2. 第二，盲目在视图里开 Detached Task，忘记页面消失时 cancel，导致内存和回调泄漏。
        3. 第三，把非 Sendable 可变状态跨 actor 传递，开启 Swift 6 StrictConcurrency 后立刻暴露数据竞争。
        4. 第四，高频 UI 刷新应该用 TimelineView 或受控节流，而不是每毫秒发 Combine 事件。
        5. 总结一句话：先划清隔离域边界，再用值类型传递快照，并发代码就能又稳又干净。
        """
        let source = ShortVideoSourceInput.from(answer: answer, topic: "Swift 6 并发最容易踩的坑", modelName: "Claude")

        let p15 = ShortVideoScriptService.generateInstant(from: source, template: .burst15s)
        let p45 = ShortVideoScriptService.generateInstant(from: source, template: .tips45s)
        let p90 = ShortVideoScriptService.generateInstant(from: source, template: .deepReview90s)
        let p3m = ShortVideoScriptService.generateInstant(from: source, template: .bilibiliKnowledge3Min)

        XCTAssertLessThan(p15.shots.count, p90.shots.count)
        XCTAssertLessThanOrEqual(p45.shots.count, p3m.shots.count)
        XCTAssertEqual(p3m.platform, .bilibili)
        // 口播稿中不应残留 Markdown 粗体符号
        XCTAssertFalse(p45.fullSpokenScript.contains("**"))
    }

    // MARK: - 6. 流式大模型精编（Mock LLMClient 校验分片回调与 JSON 解析）

    func testStreamingLLMRefinementParsesFencedJSONAndDeliversPartialCallbacks() async throws {
        let baseSource = ShortVideoSourceInput.from(
            answer: "先用模块化单体快速上线，等团队超过 30 人再按业务边界拆微服务。",
            topic: "创业团队选单体还是微服务"
        )
        let baseProject = ShortVideoScriptService.generateInstant(from: baseSource, template: .burst15s)

        let mockJSON = """
        ```json
        {
          "title": "别一上来就写微服务！创业团队真会被拖垮",
          "coverHeadlines": [
            { "styleLabel": "反常识悬念", "mainTitle": "3人团队写微服务？纯属自找苦吃", "subtitle": "先活下来再谈拆分", "badgeText": "15秒避坑" },
            { "styleLabel": "多AI交锋", "mainTitle": "AI一致劝退：小团队别碰微服务", "subtitle": "模块化单体才是王道", "badgeText": "架构实测" },
            { "styleLabel": "结论直给", "mainTitle": "记住一条线：30人以内死磕单体", "subtitle": "省下80%运维时间", "badgeText": "建议收藏" }
          ],
          "openingHook": {
            "visualCue": "近景直视镜头摆手叫停",
            "audioCue": "警报短音效 + 重低音",
            "spokenLine": "刚创业只有三个人，千万别一上来就搞微服务！",
            "onScreenTitle": "3人别搞微服务！"
          },
          "shots": [
            {
              "role": "hook",
              "framing": "extremeCloseUp",
              "visualPrompt": "镜头微推，直视镜头强调",
              "spokenLine": "刚创业只有三个人，千万别一上来就搞微服务！",
              "onScreenText": "3人别搞微服务",
              "soundEffect": "咔嚓转场",
              "pauseAfterSeconds": 0.2
            },
            {
              "role": "clash",
              "framing": "splitComparison",
              "visualPrompt": "左右对比运维复杂度与迭代速度",
              "spokenLine": "你以为微服务很高级，结果天天都在查链路、写网关、修部署。",
              "onScreenText": "运维吃掉一半时间",
              "soundEffect": "翻转音效",
              "pauseAfterSeconds": 0.25,
              "speakerTag": "架构实测"
            },
            {
              "role": "takeaway",
              "framing": "closeUp",
              "visualPrompt": "放慢语速比出数字一",
              "spokenLine": "一句话结论：团队没到三十人，先写好模块化单体，活下来最重要！",
              "onScreenText": "30人内死磕单体",
              "soundEffect": "定格印章音",
              "pauseAfterSeconds": 0.0
            }
          ]
        }
        ```
        """

        // 将 JSON 切成多片流式到达
        let midpoint = mockJSON.index(mockJSON.startIndex, offsetBy: mockJSON.count / 2)
        let mockClient = MockStreamingLLMClient(chunks: [
            String(mockJSON[..<midpoint]),
            String(mockJSON[midpoint...])
        ])
        let dummyProvider = ProviderConfig(displayName: "MockGPT", kind: .openAICompatible, model: "mock-1", enabled: true)

        actor Counter {
            var count = 0
            func increment() { count += 1 }
            func value() -> Int { count }
        }
        let callbackCounter = Counter()

        let refined = try await ShortVideoScriptService.streamRefine(
            project: baseProject,
            source: baseSource,
            style: .punchySpoken,
            provider: dummyProvider,
            apiKey: "test-key",
            client: mockClient,
            onPartialText: { _ in
                Task { await callbackCounter.increment() }
            }
        )

        // 让 Task 队列消化回调
        await Task.yield()
        let callbackCount = await callbackCounter.value()

        XCTAssertEqual(refined.title, "别一上来就写微服务！创业团队真会被拖垮")
        XCTAssertEqual(refined.shots.count, 3)
        XCTAssertEqual(refined.coverHeadlines.count, 3)
        XCTAssertEqual(refined.shots[1].speakerTag, "架构实测")
        XCTAssertGreaterThan(refined.totalDurationSeconds, 5.0)
        XCTAssertGreaterThanOrEqual(callbackCount, 1)
    }

    // MARK: - 7. 呼吸短句自动断行（严格单行 ≤14 等效汉字且不腰斩英文单词）

    func testBreathPhraseSegmentationEnforcesMax14ChineseCharsAndProtectsEnglishWords() {
        let longSpoken = "你以为把隔夜米饭放进微波炉里彻底加热三分钟就能杀光所有细菌吗，其实蜡样芽孢杆菌产生的耐热毒素连 GPT-4o 和 Claude 都明确警告根本煮不死！"
        let phrases = ShortVideoScriptService.splitIntoBreathPhrases(
            longSpoken,
            options: ShortVideoSubtitleOptions(maxChineseCharsPerLine: 14)
        )

        XCTAssertGreaterThanOrEqual(phrases.count, 4)
        for line in phrases {
            let visualWidth = SpeechDurationEstimator.visualChineseWidth(of: line)
            XCTAssertLessThanOrEqual(
                visualWidth,
                14.0,
                "字幕行「\(line)」等效汉字宽度 \(visualWidth) 超过了 14 字防遮挡上限"
            )
            // 严禁行末残留孤立逗号或句号
            XCTAssertFalse(line.hasSuffix("，"))
            XCTAssertFalse(line.hasSuffix("。"))
        }

        // 英文单词/模型名不能被从中间切断
        let rejoined = phrases.joined(separator: " ")
        XCTAssertTrue(rejoined.contains("GPT-4o"))
        XCTAssertTrue(rejoined.contains("Claude"))
    }

    // MARK: - 8. 标准 SRT 时间码格式 `00:00:03,200 --> ...` 与单调零重叠校验

    func testSRTTimecodeFormatAndMonotonicNonOverlappingExport() {
        XCTAssertEqual(ShortVideoScriptService.formatSRTTimecode(0), "00:00:00,000")
        XCTAssertEqual(ShortVideoScriptService.formatSRTTimecode(3.2), "00:00:03,200")
        XCTAssertEqual(ShortVideoScriptService.formatSRTTimecode(65.085), "00:01:05,085")
        XCTAssertEqual(ShortVideoScriptService.formatSRTTimecode(3661.5), "01:01:01,500")

        let shots = [
            ShortVideoShot(
                role: .hook,
                spokenLine: "千万别信直觉！隔夜米饭热透也危险。",
                pauseAfterSeconds: 0.2,
                lockedDurationSeconds: 3.2
            ),
            ShortVideoShot(
                role: .takeaway,
                spokenLine: "记住一句话：超过两小时直接倒掉更安全。",
                pauseAfterSeconds: 0.0,
                lockedDurationSeconds: 3.0
            )
        ]
        let project = ShortVideoScriptProject(
            title: "隔夜米饭真相",
            topic: "隔夜米饭还能吃吗",
            template: .burst15s,
            coverHeadlines: [ShortVideoCoverHeadline(styleLabel: "悬念", mainTitle: "隔夜米饭真相", isSelected: true)],
            openingHook: ShortVideoOpeningHook(visualCue: "特写", audioCue: "重击", spokenLine: shots[0].spokenLine, onScreenTitle: "热透也危险"),
            shots: shots
        )

        let cues = ShortVideoScriptService.buildSubtitleCues(for: project)
        XCTAssertGreaterThanOrEqual(cues.count, 3)

        // 每条字幕严格有效时长且时间轴单调无重叠
        for idx in cues.indices {
            XCTAssertEqual(cues[idx].index, idx + 1)
            XCTAssertGreaterThan(cues[idx].endSeconds, cues[idx].startSeconds)
            if idx > 0 {
                XCTAssertGreaterThanOrEqual(cues[idx].startSeconds, cues[idx - 1].endSeconds)
            }
        }

        let srt = ShortVideoScriptService.exportSRT(project: project)
        // 验证存在标准 SRT 时间码行（逗号毫秒 + ` --> `），且第一镜尾正好落于 `00:00:03,200`
        let regex = try! NSRegularExpression(pattern: #"\d{2}:\d{2}:\d{2},\d{3} --> \d{2}:\d{2}:\d{2},\d{3}"#)
        let matches = regex.matches(in: srt, range: NSRange(srt.startIndex..., in: srt))
        XCTAssertEqual(matches.count, cues.count)
        XCTAssertTrue(srt.contains("00:00:03,200"))
    }

    // MARK: - 9. 标准 WebVTT 格式与磁盘文件保存回读

    func testWebVTTExportFormatAndDiskFileSaveRoundTrip() throws {
        XCTAssertEqual(ShortVideoScriptService.formatVTTTimecode(3.2), "00:00:03.200")

        let source = ShortVideoSourceInput.from(turn: makeFourModelClashTurn(), mode: .council)
        let project = ShortVideoScriptService.generateInstant(from: source, template: .burst15s)

        let vtt = ShortVideoScriptService.exportWebVTT(project: project)
        XCTAssertTrue(vtt.hasPrefix("WEBVTT\n"))
        XCTAssertTrue(vtt.contains(" --> "))
        // WebVTT 必须用点号毫秒，不应出现逗号时间码
        XCTAssertFalse(vtt.contains(",000 -->"))

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-short-video-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let srtURL = try ShortVideoScriptService.saveSubtitleFile(project: project, format: .srt, directory: tempDir)
        let vttURL = try ShortVideoScriptService.saveSubtitleFile(project: project, format: .vtt, directory: tempDir)

        XCTAssertEqual(srtURL.pathExtension, "srt")
        XCTAssertEqual(vttURL.pathExtension, "vtt")
        XCTAssertEqual(try String(contentsOf: srtURL, encoding: .utf8), ShortVideoScriptService.exportSRT(project: project))
        XCTAssertEqual(try String(contentsOf: vttURL, encoding: .utf8), vtt)
    }

    // MARK: - 10. 提词器播放状态机、镜像翻转与跳句控制

    func testTeleprompterSettingsMirrorFlipAndPlaybackNavigation() {
        var settings = TeleprompterSettings(wpm: 220, fontSize: 40, isMirroredHorizontally: false)
        XCTAssertEqual(settings.horizontalScaleX, 1.0)
        settings.isMirroredHorizontally = true
        XCTAssertEqual(settings.horizontalScaleX, -1.0)

        // 边界钳制
        settings.adjustWPM(by: 500)
        XCTAssertEqual(settings.wpm, TeleprompterSettings.wpmRange.upperBound)
        settings.adjustFontSize(by: -100)
        XCTAssertEqual(settings.fontSize, TeleprompterSettings.fontSizeRange.lowerBound)

        let source = ShortVideoSourceInput.from(turn: makeFourModelClashTurn(), mode: .council)
        let project = ShortVideoScriptService.generateInstant(from: source, template: .tips45s)

        var playback = TeleprompterPlaybackState()
        XCTAssertEqual(playback.activeShotIndex(in: project.shots), 0)

        playback.jumpToNextShot(in: project.shots)
        XCTAssertEqual(playback.activeShotIndex(in: project.shots), 1)
        XCTAssertEqual(playback.elapsedSeconds, project.shots[1].startSeconds, accuracy: 0.001)

        // 播放推进 2 秒，快倍速应推进超过 2 秒时间轴距离
        playback.isPlaying = true
        let before = playback.elapsedSeconds
        playback.advance(
            deltaSeconds: 2.0,
            projectPaceWPM: 200,
            teleprompterWPM: 300,
            totalDuration: project.totalDurationSeconds
        )
        XCTAssertEqual(playback.elapsedSeconds - before, 3.0, accuracy: 0.01)

        // 回退上一镜（当前镜内推进 > 1.2s 时先回到当前镜开头）
        playback.jumpToPreviousShot(in: project.shots)
        XCTAssertEqual(playback.elapsedSeconds, project.shots[playback.activeShotIndex(in: project.shots)].startSeconds, accuracy: 0.001)
    }

    // MARK: - 11. iPhone Duo 7.6" 内屏 24pt 折痕留白与盲操控制台布局校验

    func testIPhoneDuoNearCameraSplitLayoutRespects24ptCreaseAndBlindControls() {
        let innerContext = iPhoneDuoLayoutContext(
            posture: .innerUnfolded,
            previewMode: .inner76,
            containerSize: iPhoneDuoSpec.innerLogicalPortraitSize,
            isSimulatedPreview: true
        )
        let duoLayout = TeleprompterDuoLayout.resolve(
            context: innerContext,
            containerSize: iPhoneDuoSpec.innerLogicalPortraitSize
        )

        XCTAssertTrue(duoLayout.usesNearCameraSplit)
        XCTAssertEqual(duoLayout.creaseHeight, 24)
        XCTAssertEqual(duoLayout.creaseHeight, iPhoneDuoSpec.innerHingeSafeGutter)
        // 上半屏近前置镜头滚词区 + 24pt 折痕 + 下半屏盲操台 = 完整容器高度
        XCTAssertEqual(
            duoLayout.upperTeleprompterHeight + duoLayout.creaseHeight + duoLayout.lowerConsoleHeight,
            iPhoneDuoSpec.innerLogicalPortraitSize.height,
            accuracy: 1.0
        )
        XCTAssertGreaterThanOrEqual(TeleprompterDuoLayout.blindPrimaryControlHeight, 68)
        XCTAssertGreaterThanOrEqual(TeleprompterDuoLayout.blindSecondaryControlHeight, iPhoneDuoChromeMetrics.minimumTouchTarget)

        // 外屏 5.4" 默认走标准单屏模式（无折痕高度）
        let outerLayout = TeleprompterDuoLayout.resolve(
            context: .defaultOuterCompact,
            containerSize: iPhoneDuoSpec.outerLogicalSize
        )
        XCTAssertFalse(outerLayout.usesNearCameraSplit)
        XCTAssertEqual(outerLayout.creaseHeight, 0)
    }

    // MARK: - 12. 视频发布简介标签包、Markdown/SRT 双导出与 Codable 持久化回读

    func testPublishPackMarkdownDualExportBundleAndCodableRoundTrip() throws {
        let source = ShortVideoSourceInput.from(turn: makeFourModelClashTurn(), mode: .council)
        var project = ShortVideoScriptService.generateInstant(from: source, template: .deepReview90s, platform: .bilibili)
        let pack = ShortVideoScriptService.generatePublishPack(for: project)
        project.publishPack = pack

        XCTAssertEqual(pack.platform, .bilibili)
        XCTAssertEqual(pack.titleOptions.count, 3)
        XCTAssertFalse(pack.caption.isEmpty)
        XCTAssertGreaterThanOrEqual(pack.hashtags.count, 5)
        XCTAssertTrue(pack.hashtags.allSatisfy { $0.hasPrefix("#") })
        XCTAssertFalse(pack.pinnedComment.isEmpty)

        // 测试 Markdown + SRT 一键双导出
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-dual-export-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let bundle = try ShortVideoScriptService.exportDualBundle(
            project: project,
            subtitleFormat: .srt,
            directory: tempDir
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: bundle.markdownURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: bundle.subtitleURL.path))
        XCTAssertTrue(bundle.markdownContent.contains("## 结构化分镜脚本表"))
        XCTAssertTrue(bundle.markdownContent.contains("## 视频发布简介与热门标签包"))
        XCTAssertTrue(bundle.subtitleContent.contains(" --> "))

        // Codable 编解码无损回读
        let encoded = try JSONEncoder().encode(project)
        let decoded = try JSONDecoder().decode(ShortVideoScriptProject.self, from: encoded)
        XCTAssertEqual(decoded, project)
    }
}
