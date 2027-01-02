import Foundation

// MARK: - 源素材抽象与大模型精编选项

/// 参与短视频分镜编排的单个模型观点摘要。
struct ShortVideoModelViewpoint: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var modelName: String
    var verdict: String
    var summary: String
    var rawText: String
    var isDissenting: Bool

    init(
        id: UUID = UUID(),
        modelName: String,
        verdict: String = "",
        summary: String,
        rawText: String = "",
        isDissenting: Bool = false
    ) {
        self.id = id
        self.modelName = modelName
        self.verdict = verdict
        self.summary = summary
        self.rawText = rawText.isEmpty ? summary : rawText
        self.isDissenting = isDissenting
    }
}

/// 短视频脚本生成输入载荷：既支持单条 AI 回答，也支持多模型议会/对比/辩论的分歧结果。
struct ShortVideoSourceInput: Hashable, Sendable {
    var topic: String
    var singleAnswer: String?
    var viewpoints: [ShortVideoModelViewpoint]
    var consensusSummary: String?
    var divergenceFocus: String?
    var finalConclusion: String?
    var sourceLabel: String

    init(
        topic: String,
        singleAnswer: String? = nil,
        viewpoints: [ShortVideoModelViewpoint] = [],
        consensusSummary: String? = nil,
        divergenceFocus: String? = nil,
        finalConclusion: String? = nil,
        sourceLabel: String = "AI 对话回答"
    ) {
        self.topic = topic
        self.singleAnswer = singleAnswer
        self.viewpoints = viewpoints
        self.consensusSummary = consensusSummary
        self.divergenceFocus = divergenceFocus
        self.finalConclusion = finalConclusion
        self.sourceLabel = sourceLabel
    }

    /// 是否包含多方 AI 观点交锋素材。
    var hasMultiModelClash: Bool {
        viewpoints.count >= 2
    }

    /// 从任意单条 AI 回答快速构建素材。
    static func from(
        answer: String,
        topic: String,
        modelName: String = "AI 助手"
    ) -> ShortVideoSourceInput {
        let cleanTopic = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAnswer = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        return ShortVideoSourceInput(
            topic: cleanTopic.isEmpty ? "AI 高能解答" : cleanTopic,
            singleAnswer: cleanAnswer,
            viewpoints: cleanAnswer.isEmpty ? [] : [
                ShortVideoModelViewpoint(
                    modelName: modelName,
                    verdict: "",
                    summary: ShortVideoScriptService.firstOralSentence(from: cleanAnswer, maxChars: 42),
                    rawText: cleanAnswer,
                    isDissenting: false
                )
            ],
            finalConclusion: nil,
            sourceLabel: "单模型回答 · \(modelName)"
        )
    }

    /// 从 Kown 单轮 `Turn`（支持 Direct / Council / Compare / Debate / Tournament）自动提取观点与分歧。
    static func from(
        turn: Turn,
        mode: ConversationMode = .council,
        anonymizeModels: Bool = false
    ) -> ShortVideoSourceInput {
        let promptText = turn.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let topic = promptText.isEmpty ? "AI 观点实测" : promptText

        // 收集各家最新有效发言（Debate 优先取最后一轮辩论，其余取 turn.responses）
        var orderedIDs: [String] = []
        var rawMap: [String: String] = [:]

        if let debateRounds = turn.debateRounds, !debateRounds.isEmpty {
            for round in debateRounds {
                for pid in round.panelOrder {
                    if let text = round.responses[pid]?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !text.isEmpty {
                        if !orderedIDs.contains(pid) { orderedIDs.append(pid) }
                        if let existing = rawMap[pid], !existing.isEmpty {
                            rawMap[pid] = existing + "\n" + text
                        } else {
                            rawMap[pid] = text
                        }
                    }
                }
            }
        }

        if orderedIDs.isEmpty {
            let candidateIDs = turn.panelOrder.isEmpty ? Array(turn.responses.keys).sorted() : turn.panelOrder
            for pid in candidateIDs {
                if let text = turn.responses[pid]?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !text.isEmpty {
                    orderedIDs.append(pid)
                    rawMap[pid] = text
                }
            }
        }

        let finalConclusion = [
            turn.synthesizedConclusion?.text,
            turn.chairSummary,
            turn.summaryText
        ]
        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
        .first { !$0.isEmpty }

        if orderedIDs.count >= 2 {
            let glanceEntries: [GlanceResponseEntry] = orderedIDs.enumerated().map { idx, pid in
                let cfg = turn.providerSnapshot[pid]
                let providerName = cfg?.displayName ?? "AI \(idx + 1)"
                let modelName = cfg?.model ?? providerName
                return GlanceResponseEntry(
                    providerName: providerName,
                    modelName: modelName,
                    responseText: rawMap[pid] ?? ""
                )
            }
            let summary = GlanceVerdictExtractor.extractInstant(
                turnID: turn.id,
                prompt: topic,
                entries: glanceEntries,
                anonymizeLabels: anonymizeModels
            )
            let viewpoints: [ShortVideoModelViewpoint] = zip(summary.cards, orderedIDs).map { card, pid in
                ShortVideoModelViewpoint(
                    modelName: card.displayLabel,
                    verdict: card.heroVerdict,
                    summary: card.oneLineReason,
                    rawText: rawMap[pid] ?? card.oneLineReason,
                    isDissenting: card.isMinorityDissent
                )
            }
            let consensusLine = turn.consensusAnalysis?.agreements.first ?? summary.consensusHeadline
            let divergenceLine = turn.consensusAnalysis?.disagreementPoints?.first?.point
                ?? turn.consensusAnalysis?.disagreements.first
                ?? summary.divergenceSubtitle

            return ShortVideoSourceInput(
                topic: topic,
                singleAnswer: finalConclusion ?? rawMap[orderedIDs[0]],
                viewpoints: viewpoints,
                consensusSummary: consensusLine,
                divergenceFocus: divergenceLine,
                finalConclusion: finalConclusion,
                sourceLabel: "\(mode.localizedDisplayName) · \(viewpoints.count) 模型交锋"
            )
        }

        if let firstID = orderedIDs.first, let answer = rawMap[firstID] {
            let modelName = turn.providerSnapshot[firstID]?.displayName ?? "AI 助手"
            return ShortVideoSourceInput(
                topic: topic,
                singleAnswer: answer,
                viewpoints: [
                    ShortVideoModelViewpoint(
                        modelName: modelName,
                        verdict: "",
                        summary: ShortVideoScriptService.firstOralSentence(from: answer, maxChars: 42),
                        rawText: answer,
                        isDissenting: false
                    )
                ],
                finalConclusion: finalConclusion,
                sourceLabel: "\(mode.localizedDisplayName) · \(modelName)"
            )
        }

        return ShortVideoSourceInput(
            topic: topic,
            singleAnswer: finalConclusion,
            viewpoints: [],
            finalConclusion: finalConclusion,
            sourceLabel: mode.localizedDisplayName
        )
    }

    /// 从整段会话挑选最新有效轮次构建短视频素材。
    static func from(conversation: Conversation, anonymizeModels: Bool = false) -> ShortVideoSourceInput {
        if let latest = conversation.turns.last(where: {
            !$0.responses.isEmpty || ($0.chairSummary?.isEmpty == false) || ($0.debateRounds?.isEmpty == false)
        }) {
            return from(turn: latest, mode: conversation.mode, anonymizeModels: anonymizeModels)
        }
        return ShortVideoSourceInput(
            topic: conversation.title.isEmpty ? "AI 观点拆解" : conversation.title,
            sourceLabel: conversation.mode.localizedDisplayName
        )
    }
}

/// 流式大模型口播精编风格。
enum ShortVideoRewriteStyle: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case punchySpoken
    case sharpenConflict
    case compressToTarget
    case bilibiliDepth

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .punchySpoken:     return "口语强节奏"
        case .sharpenConflict:  return "放大观点交锋"
        case .compressToTarget: return "精准控时压缩"
        case .bilibiliDepth:    return "知识区深度拆解"
        }
    }

    var instruction: String {
        switch self {
        case .punchySpoken:
            return "彻底改写为镜头前脱口而出的口语节奏，消灭书面连接词，每句 8~18 字，强气口停顿，前 3 秒必须用反常识问题抓停。"
        case .sharpenConflict:
            return "放大多家 AI 的核心分歧与立场对撞，营造「多数派 vs 少数反杀派」的戏剧张力，最后给出一锤定音的一句话实操结论。"
        case .compressToTarget:
            return "严格向模板目标秒数收敛，删掉一切铺垫废话，只保留最炸裂的钩子、最核心的论点碰撞与一句让人愿意收藏的结语。"
        case .bilibiliDepth:
            return "兼顾信息密度与故事感，拆出清晰的底层逻辑、案例证据与适用边界，让 B 站知识区观众看完愿意一键三连。"
        }
    }
}

/// 短视频脚本工坊错误类型。
enum ShortVideoScriptError: LocalizedError, Equatable, Sendable {
    case emptySource
    case noEnabledProvider
    case invalidRefinedJSON(String)
    case emptyShots
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptySource:
            return "素材为空，请先输入主题或选择一轮 AI 回答。"
        case .noEnabledProvider:
            return "未找到已启用的文本模型，请在设置中启用至少一个非 CLI 模型并配置 API Key。"
        case .invalidRefinedJSON(let detail):
            return "模型精编结果解析失败：\(detail)"
        case .emptyShots:
            return "脚本不包含有效分镜，无法继续处理。"
        case .exportFailed(let detail):
            return "导出失败：\(detail)"
        }
    }
}

// MARK: - 短视频分镜脚本核心服务（启发式秒转 + 流式大模型精编）

enum ShortVideoScriptService {

    // MARK: - 1. 启发式秒转爆款分镜引擎（零延迟本地生成）

    /// 将任意 AI 回答或多模型分歧结果即时编排为：
    /// 「反常识提问开场 → 多方 AI 观点交锋高潮 → 一句话结论收尾」的高完播率短视频分镜工程。
    static func generateInstant(
        from source: ShortVideoSourceInput,
        template: ShortVideoTemplate = .tips45s,
        platform: ShortVideoPlatform? = nil,
        pace: SpeechPaceProfile? = nil
    ) -> ShortVideoScriptProject {
        let resolvedPlatform = platform ?? template.defaultPlatform
        let resolvedPace = pace ?? template.defaultSpeechPace
        let cleanTopic = normalizeTopic(source.topic)

        let coverHeadlines = buildCoverHeadlines(topic: cleanTopic, source: source, template: template)
        let hookShot = buildOpeningHookShot(topic: cleanTopic, source: source, template: template)
        let openingHook = ShortVideoOpeningHook(
            visualCue: hookShot.visualPrompt,
            audioCue: hookShot.soundEffect,
            spokenLine: hookShot.spokenLine,
            onScreenTitle: hookShot.onScreenText,
            targetSeconds: 3.0
        )

        var shots: [ShortVideoShot] = [hookShot]
        shots.append(contentsOf: buildBodyShots(topic: cleanTopic, source: source, template: template))
        shots.append(buildTakeawayShot(topic: cleanTopic, source: source, template: template))
        if template != .burst15s {
            shots.append(buildCTAShot(topic: cleanTopic, platform: resolvedPlatform, template: template))
        }

        let title = coverHeadlines.first?.mainTitle ?? cleanTopic
        return ShortVideoScriptProject(
            title: title,
            topic: cleanTopic,
            platform: resolvedPlatform,
            template: template,
            pace: resolvedPace,
            coverHeadlines: coverHeadlines,
            openingHook: openingHook,
            shots: shots,
            publishPack: nil,
            sourceSummary: source.sourceLabel
        )
    }

    // MARK: - 2. 流式大模型精编（Prompt 构建 + 容错 JSON 解析 + 异步流式调用）

    /// 构造流式大模型口播精编 Prompt，明确要求输出可回填分镜表的严格 JSON。
    static func buildRefinementPrompt(
        project: ShortVideoScriptProject,
        source: ShortVideoSourceInput? = nil,
        style: ShortVideoRewriteStyle = .punchySpoken
    ) -> (system: String, user: String) {
        let targetSec = Int(project.template.targetDurationSeconds)
        let system = """
        你是一名千万粉丝级短视频编导与口播导演，精通抖音、视频号、Instagram Reels 与 B 站知识区高完播率脚本结构。
        请遵循「反常识提问开场（黄金前3秒）→ 多方 AI 观点交锋高潮 → 一句话结论收尾」的叙事弧线，对脚本做口语化精编。
        精编风格要求：\(style.instruction)
        平台特性（\(project.platform.displayName) · \(project.platform.aspectRatioLabel)）：\(project.platform.pacingTip)

        严格输出要求：
        1. 仅输出**严格 JSON**（不要任何开场白或额外解释）。
        2. 总口播时长控制在 \(targetSec) 秒左右（当前语速中文 \(Int(project.pace.chineseCharsPerMinute)) 字/分，英文 \(Int(project.pace.englishWordsPerMinute)) 词/分），分镜数约 \(project.template.recommendedShotCount) 条。
        3. 口播台词禁止出现 Markdown 符号（不要 **、#、列表符号），直接写镜头前说的话。
        4. JSON 结构如下：
        {
          "title": "成片标题",
          "coverHeadlines": [
            { "styleLabel": "反常识悬念", "mainTitle": "10~14字主标题", "subtitle": "副标题", "badgeText": "角标" },
            { "styleLabel": "多AI交锋", "mainTitle": "10~14字主标题", "subtitle": "副标题", "badgeText": "角标" },
            { "styleLabel": "结论直给", "mainTitle": "10~14字主标题", "subtitle": "副标题", "badgeText": "角标" }
          ],
          "openingHook": {
            "visualCue": "首帧画面动作",
            "audioCue": "首帧音效",
            "spokenLine": "3秒内说完的反常识开场词",
            "onScreenTitle": "屏幕正中大字"
          },
          "shots": [
            {
              "role": "hook | setup | clash | evidence | takeaway | cta",
              "framing": "extremeCloseUp | closeUp | mediumCloseUp | mediumShot | splitComparison | bRollInsert | overShoulder",
              "visualPrompt": "景别与画面动作提示",
              "spokenLine": "自然顺口的口播台词",
              "onScreenText": "简短屏幕花字（<=10字）",
              "soundEffect": "音效或BGM变化",
              "pauseAfterSeconds": 0.25,
              "speakerTag": "可选模型来源名或null"
            }
          ]
        }
        """

        var userSections: [String] = [
            "【主题】\(project.topic)",
            "【模板】\(project.template.displayName)（目标 \(targetSec)s，结构：\(project.template.structureSummary)）",
            "【当前草稿分镜】"
        ]
        for shot in project.shots {
            let tag = shot.speakerTag.map { "[\($0)] " } ?? ""
            userSections.append(
                "镜 \(shot.index) (\(shot.role.displayName) · \(shot.timeRangeLabel)): \(tag)\(shot.spokenLine) | 花字：\(shot.onScreenText)"
            )
        }
        if let source {
            if !source.viewpoints.isEmpty {
                userSections.append("\n【原始模型观点素材】")
                for vp in source.viewpoints.prefix(6) {
                    let badge = vp.isDissenting ? "（异议派）" : ""
                    let snippet = truncateText(stripMarkdown(vp.rawText), maxChars: 280)
                    userSections.append("- \(vp.modelName)\(badge)：\(snippet)")
                }
            } else if let answer = source.singleAnswer, !answer.isEmpty {
                userSections.append("\n【原始 AI 回答素材】\n\(truncateText(stripMarkdown(answer), maxChars: 1200))")
            }
            if let div = source.divergenceFocus, !div.isEmpty {
                userSections.append("【核心分歧点】\(div)")
            }
            if let final = source.finalConclusion, !final.isEmpty {
                userSections.append("【参考结论】\(truncateText(stripMarkdown(final), maxChars: 360))")
            }
        }
        return (system, userSections.joined(separator: "\n"))
    }

    /// 纯函数：将大模型返回的 JSON（兼容 ```json 代码块包裹与前后杂音）解析并回填为重算时间轴后的分镜工程。
    static func parseRefinedProjectJSON(
        _ raw: String,
        fallback: ShortVideoScriptProject
    ) throws -> ShortVideoScriptProject {
        let jsonStr = extractJSONObjectString(from: raw)
        guard let data = jsonStr.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ShortVideoScriptError.invalidRefinedJSON("未找到合法 JSON 对象")
        }

        guard let rawShots = root["shots"] as? [[String: Any]] else {
            throw ShortVideoScriptError.invalidRefinedJSON("缺少 shots 数组")
        }

        var parsedShots: [ShortVideoShot] = []
        for (idx, item) in rawShots.enumerated() {
            let spoken = stripMarkdown((item["spokenLine"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !spoken.isEmpty else { continue }

            let role = parseShotRole(item["role"] as? String, index: idx, total: rawShots.count)
            let framing = parseFraming(item["framing"] as? String, role: role)
            let visual = ((item["visualPrompt"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let onScreen = ((item["onScreenText"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let sfx = ((item["soundEffect"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let speakerTagRaw = ((item["speakerTag"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let speakerTag = speakerTagRaw.isEmpty || speakerTagRaw.lowercased() == "null" ? nil : speakerTagRaw
            let pause: TimeInterval
            if let d = item["pauseAfterSeconds"] as? Double {
                pause = d
            } else if let n = item["pauseAfterSeconds"] as? Int {
                pause = Double(n)
            } else {
                pause = 0.25
            }

            parsedShots.append(
                ShortVideoShot(
                    index: parsedShots.count + 1,
                    role: role,
                    framing: framing,
                    visualPrompt: visual.isEmpty ? framing.shootingTip : visual,
                    spokenLine: spoken,
                    onScreenText: onScreen.isEmpty ? deriveOnScreenText(from: spoken) : onScreen,
                    soundEffect: sfx.isEmpty ? defaultSoundEffect(for: role) : sfx,
                    pauseAfterSeconds: pause,
                    speakerTag: speakerTag
                )
            )
        }

        guard !parsedShots.isEmpty else {
            throw ShortVideoScriptError.emptyShots
        }

        // 解析 3 个封面大字方案（不足 3 个则用 fallback 补齐）
        var covers: [ShortVideoCoverHeadline] = []
        if let rawCovers = root["coverHeadlines"] as? [[String: Any]] {
            for (idx, item) in rawCovers.prefix(3).enumerated() {
                let main = ((item["mainTitle"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !main.isEmpty else { continue }
                let style = ((item["styleLabel"] as? String) ?? "封面方案 \(idx + 1)")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let sub = ((item["subtitle"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let badge = ((item["badgeText"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                covers.append(
                    ShortVideoCoverHeadline(
                        styleLabel: style.isEmpty ? "封面方案 \(idx + 1)" : style,
                        mainTitle: main,
                        subtitle: sub,
                        badgeText: badge,
                        isSelected: covers.isEmpty
                    )
                )
            }
        }
        if covers.count < 3 {
            for candidate in fallback.coverHeadlines where covers.count < 3 {
                var item = candidate
                item.isSelected = covers.isEmpty
                covers.append(item)
            }
        }

        // 解析黄金前 3 秒钩子
        let hookObj = root["openingHook"] as? [String: Any]
        let firstShot = parsedShots[0]
        let openingHook = ShortVideoOpeningHook(
            visualCue: nonEmpty(hookObj?["visualCue"] as? String, fallback: firstShot.visualPrompt),
            audioCue: nonEmpty(hookObj?["audioCue"] as? String, fallback: firstShot.soundEffect),
            spokenLine: nonEmpty(hookObj?["spokenLine"] as? String, fallback: firstShot.spokenLine),
            onScreenTitle: nonEmpty(hookObj?["onScreenTitle"] as? String, fallback: firstShot.onScreenText),
            targetSeconds: fallback.openingHook.targetSeconds
        )

        let refinedTitle = nonEmpty(root["title"] as? String, fallback: covers.first?.mainTitle ?? fallback.title)

        return ShortVideoScriptProject(
            id: fallback.id,
            title: refinedTitle,
            topic: fallback.topic,
            platform: fallback.platform,
            template: fallback.template,
            pace: fallback.pace,
            coverHeadlines: covers,
            openingHook: openingHook,
            shots: parsedShots,
            publishPack: fallback.publishPack,
            sourceSummary: fallback.sourceSummary,
            createdAt: fallback.createdAt,
            updatedAt: Date()
        )
    }

    /// 解析当前已启用的非 CLI 文本模型与 API Key（优先主席模型，其次首个可用模型）。
    @MainActor
    static func resolveEnabledProvider(
        preferred: ProviderConfig? = nil,
        explicitAPIKey: String? = nil
    ) -> (config: ProviderConfig, apiKey: String)? {
        let providers = ProviderConfigStore.load()
        let chosen: ProviderConfig?
        if let preferred, !preferred.kind.isCLI {
            chosen = preferred
        } else {
            chosen = providers.first { $0.isChair && $0.enabled && !$0.kind.isCLI }
                ?? providers.first { $0.enabled && !$0.kind.isCLI }
        }
        guard let cfg = chosen else { return nil }
        let key = explicitAPIKey ?? ((try? KeychainStore.load(id: cfg.id)) ?? "")
        let isLocal = cfg.vendor == "ollama"
            || cfg.baseURL.lowercased().contains("localhost")
            || cfg.baseURL.lowercased().contains("127.0.0.1")
            || cfg.kind == .appleFM
        if key.isEmpty && !isLocal { return nil }
        return (cfg, key)
    }

    /// 调用已启用模型流式精编脚本：持续通过 `onPartialText` 回吐流式文本，完成后解析为重算时间轴的新工程。
    static func streamRefine(
        project: ShortVideoScriptProject,
        source: ShortVideoSourceInput? = nil,
        style: ShortVideoRewriteStyle = .punchySpoken,
        provider: ProviderConfig,
        apiKey: String,
        client: LLMClient? = nil,
        onPartialText: (@Sendable (String) -> Void)? = nil
    ) async throws -> ShortVideoScriptProject {
        guard !project.shots.isEmpty else {
            throw ShortVideoScriptError.emptyShots
        }

        let promptPair = buildRefinementPrompt(project: project, source: source, style: style)
        let options = ChatOptions(
            systemPrompt: promptPair.system,
            temperature: 0.72,
            maxTokens: 2400
        )
        let resolvedClient = client ?? ProviderRegistry.client(for: provider.kind)
        var accumulated = ""

        for try await chunk in resolvedClient.stream(
            prompt: promptPair.user,
            options: options,
            config: provider,
            apiKey: apiKey
        ) {
            if case .text(let delta) = chunk {
                accumulated += delta
                onPartialText?(accumulated)
            }
        }

        return try parseRefinedProjectJSON(accumulated, fallback: project)
    }

    // MARK: - 启发式分镜构造辅助方法

    private static func buildCoverHeadlines(
        topic: String,
        source: ShortVideoSourceInput,
        template: ShortVideoTemplate
    ) -> [ShortVideoCoverHeadline] {
        let shortTopic = conciseTopicPhrase(topic, maxChars: 11)
        let modelCount = max(2, source.viewpoints.count)
        let dissent = source.viewpoints.first(where: \.isDissenting)

        let cover1 = ShortVideoCoverHeadline(
            styleLabel: "反常识悬念",
            mainTitle: "别再猜了！\(shortTopic)真相太反直觉",
            subtitle: "90% 的人第一步就踩坑",
            badgeText: "黄金 3 秒破题",
            isSelected: true
        )

        let cover2Main: String
        let cover2Sub: String
        if source.hasMultiModelClash {
            if let dissent, !dissent.verdict.isEmpty {
                cover2Main = "\(modelCount)个AI吵翻了！\(dissent.modelName)竟说「\(dissent.verdict)」"
            } else {
                cover2Main = "实测\(modelCount)大AI！关于\(shortTopic)竟吵出两派"
            }
            cover2Sub = source.divergenceFocus ?? "同一问题，多模型观点高能对撞"
        } else {
            cover2Main = "\(shortTopic)到底怎么选？3点讲透"
            cover2Sub = "实操避坑清单，看完直接抄作业"
        }

        let cover2 = ShortVideoCoverHeadline(
            styleLabel: source.hasMultiModelClash ? "多 AI 交锋" : "干货痛点",
            mainTitle: cover2Main,
            subtitle: truncateText(cover2Sub, maxChars: 22),
            badgeText: source.hasMultiModelClash ? "\(modelCount) 家 AI 实测" : template.displayName,
            isSelected: false
        )

        let cover3 = ShortVideoCoverHeadline(
            styleLabel: "结论直给",
            mainTitle: "\(template.shortBadge)讲清\(shortTopic)：记住这一句就够",
            subtitle: "直接给可执行结论，不绕弯子",
            badgeText: "建议收藏",
            isSelected: false
        )

        return [cover1, cover2, cover3]
    }

    private static func buildOpeningHookShot(
        topic: String,
        source: ShortVideoSourceInput,
        template: ShortVideoTemplate
    ) -> ShortVideoShot {
        let shortTopic = conciseTopicPhrase(topic, maxChars: 14)
        let spoken: String
        let onScreen: String
        if source.hasMultiModelClash {
            let count = source.viewpoints.count
            if template == .burst15s {
                spoken = "千万别信直觉！我把「\(shortTopic)」丢给\(count)个AI，结果它们当场吵翻了。"
            } else {
                spoken = "你以为「\(shortTopic)」只有一个标准答案？我刚同时问了\(count)个顶级AI，结果它们的回答直接打起来了！"
            }
            onScreen = "\(count)个AI当场吵翻？"
        } else {
            if template == .burst15s {
                spoken = "停一下！关于「\(shortTopic)」，绝大多数人从一开始就做反了。"
            } else {
                spoken = "刷到这条先别划走！关于「\(shortTopic)」，很多人一直用错方法，真相其实正好相反。"
            }
            onScreen = "真相正好相反！"
        }

        return ShortVideoShot(
            index: 1,
            role: .hook,
            framing: .extremeCloseUp,
            visualPrompt: "人物直视前置镜头微前倾，抬手打响指切入，屏幕顶部同步弹出问题气泡卡片",
            spokenLine: spoken,
            onScreenText: onScreen,
            soundEffect: "咔嚓转场 + 低音重击 Drop",
            pauseAfterSeconds: 0.22
        )
    }

    private static func buildBodyShots(
        topic: String,
        source: ShortVideoSourceInput,
        template: ShortVideoTemplate
    ) -> [ShortVideoShot] {
        if source.hasMultiModelClash {
            return buildMultiModelClashBodyShots(topic: topic, source: source, template: template)
        }
        return buildSingleAnswerBodyShots(topic: topic, source: source, template: template)
    }

    private static func buildMultiModelClashBodyShots(
        topic: String,
        source: ShortVideoSourceInput,
        template: ShortVideoTemplate
    ) -> [ShortVideoShot] {
        var result: [ShortVideoShot] = []
        let majority = source.viewpoints.filter { !$0.isDissenting }
        let dissenters = source.viewpoints.filter(\.isDissenting)
        let primaryMajority = majority.first ?? source.viewpoints[0]
        let primaryRival = dissenters.first ?? (source.viewpoints.count > 1 ? source.viewpoints[1] : primaryMajority)

        // 1. 痛点铺垫镜（45s 及以上模板）
        if template != .burst15s {
            let focus = nonEmpty(source.divergenceFocus, fallback: "到底该怎么判断才不踩坑")
            let setupLine: String
            switch template {
            case .tips45s:
                setupLine = "大家最纠结的其实是：\(focus)。我让多家模型背靠背盲答，分歧一下就暴露了。"
            case .deepReview90s:
                setupLine = "为了避免单一模型产生幻觉或偏见，我专门围绕「\(conciseTopicPhrase(topic, maxChars: 14))」，把同一道题同时丢给\(source.viewpoints.count)个模型盲测，核心争议全卡在「\(focus)」上。"
            case .bilibiliKnowledge3Min:
                setupLine = "平时我们单问一个 AI，很容易被它自信的语气带偏。今天这期我们直接把「\(conciseTopicPhrase(topic, maxChars: 16))」放到多模型议会里交叉验证。你会发现，真正拉开差距的分水岭，恰恰在「\(focus)」这个细节上。"
            case .burst15s:
                setupLine = ""
            }
            result.append(
                ShortVideoShot(
                    role: .setup,
                    framing: .mediumCloseUp,
                    visualPrompt: "中近景自然手势铺垫，画面一侧浮现 Kown 多模型并排提问录屏",
                    spokenLine: setupLine,
                    onScreenText: truncateText("争议焦点：\(focus)", maxChars: 12),
                    soundEffect: "轻快科技感脉冲节拍起",
                    pauseAfterSeconds: 0.25
                )
            )
        }

        // 2. 多数派 / 正方观点
        let majSummary = cleanSpokenClause(primaryMajority.summary, maxChars: template == .burst15s ? 24 : 52)
        let majVerdict = primaryMajority.verdict.isEmpty ? "主流派" : "「\(primaryMajority.verdict)」"
        let majorityLine: String
        if majority.count >= 2 {
            let names = majority.prefix(2).map(\.modelName).joined(separator: "和")
            majorityLine = "先看多数派：\(names)立场很一致，核心判断偏向\(majVerdict)，理由很直接——\(majSummary)。"
        } else {
            majorityLine = "先看\(primaryMajority.modelName)的观点，它给出了\(majVerdict)，认为\(majSummary)。"
        }
        result.append(
            ShortVideoShot(
                role: .clash,
                framing: .splitComparison,
                visualPrompt: "左屏滑入\(primaryMajority.modelName)观点高亮卡，同步标注关键词下划线",
                spokenLine: majorityLine,
                onScreenText: "\(primaryMajority.modelName)：\(nonEmpty(primaryMajority.verdict, fallback: "正方立场"))",
                soundEffect: "弹出提示音 Pop + 纸张翻页",
                pauseAfterSeconds: 0.25,
                speakerTag: primaryMajority.modelName
            )
        )

        // 3. 少数异议派 / 对立观点反杀
        let rivalSummary = cleanSpokenClause(primaryRival.summary, maxChars: template == .burst15s ? 24 : 56)
        let rivalVerdict = primaryRival.verdict.isEmpty ? "另一套解法" : "「\(primaryRival.verdict)」"
        let rivalLine: String
        if primaryRival.isDissenting {
            rivalLine = "但反转来了！\(primaryRival.modelName)直接唱反调，力挺\(rivalVerdict)，它点破了一个关键盲区：\(rivalSummary)。"
        } else {
            rivalLine = "紧接着\(primaryRival.modelName)给出了截然不同的切入点，偏向\(rivalVerdict)，强调\(rivalSummary)。"
        }
        result.append(
            ShortVideoShot(
                role: .clash,
                framing: .closeUp,
                visualPrompt: "镜头快速推近至特写，右屏弹出暖琥珀色异议高亮卡，制造观点碰撞感",
                spokenLine: rivalLine,
                onScreenText: "\(primaryRival.modelName)反杀：\(nonEmpty(primaryRival.verdict, fallback: "异议视角"))",
                soundEffect: "反转警报音 Whoosh + 鼓点停顿",
                pauseAfterSeconds: 0.28,
                speakerTag: primaryRival.modelName
            )
        )

        // 4. 其余模型的补充交锋或深度实证（45s / 90s / 3min 展开）
        let extraViewpoints = source.viewpoints.filter { $0.id != primaryMajority.id && $0.id != primaryRival.id }
        if template == .tips45s {
            if let third = extraViewpoints.first {
                let s = cleanSpokenClause(third.summary, maxChars: 44)
                result.append(
                    ShortVideoShot(
                        role: .evidence,
                        framing: .bRollInsert,
                        visualPrompt: "切入多模型对比表格 B-Roll，标红三方共同认可的硬条件",
                        spokenLine: "再补一刀，\(third.modelName)也提醒了一句非常实在的话：\(s)。把这几家放到一起看，底层共识其实已经浮出水面。",
                        onScreenText: "交叉验证看共识",
                        soundEffect: "键盘敲击 + 高亮叮声",
                        pauseAfterSeconds: 0.25,
                        speakerTag: third.modelName
                    )
                )
            } else {
                let consensus = nonEmpty(source.consensusSummary, fallback: "别只听单一立场，必须看清楚前提边界")
                result.append(
                    ShortVideoShot(
                        role: .evidence,
                        framing: .bRollInsert,
                        visualPrompt: "画面弹出双栏对比清单，逐条勾出双方共同认同的底线",
                        spokenLine: "两边吵得凶，但我把它们的底牌一对齐，发现最大共识其实是：\(cleanSpokenClause(consensus, maxChars: 42))。",
                        onScreenText: "双栏对齐最大共识",
                        soundEffect: "清脆打卡音效",
                        pauseAfterSeconds: 0.25
                    )
                )
            }
        } else if template == .deepReview90s || template == .bilibiliKnowledge3Min {
            let maxExtras = template == .bilibiliKnowledge3Min ? 3 : 2
            for extra in extraViewpoints.prefix(maxExtras) {
                let detail = extractDetailParagraph(from: extra.rawText, fallback: extra.summary, maxChars: template == .bilibiliKnowledge3Min ? 95 : 68)
                result.append(
                    ShortVideoShot(
                        role: .clash,
                        framing: .splitComparison,
                        visualPrompt: "切换至\(extra.modelName)卡片特写，右侧罗列核心论据 1-2-3",
                        spokenLine: "再来看\(extra.modelName)怎么拆解。它并没有简单站队，而是补充了这一层逻辑：\(detail)。",
                        onScreenText: "\(extra.modelName)补充维度",
                        soundEffect: "章节切换音效 Swish",
                        pauseAfterSeconds: 0.26,
                        speakerTag: extra.modelName
                    )
                )
            }

            // 深度拆解：共识边界 + 避坑实证
            let consensusText = nonEmpty(source.consensusSummary, fallback: "各方在底层逻辑上其实高度一致，真正不同的是执行优先级")
            result.append(
                ShortVideoShot(
                    role: .evidence,
                    framing: .bRollInsert,
                    visualPrompt: "切入桌面俯拍或数据对比图表，圈出「共识区」与「风险边界」",
                    spokenLine: "把所有回答横向摊开对比，你会发现一个特别有价值的规律：\(cleanSpokenClause(consensusText, maxChars: 68))。也就是说，决定成败的不是谁嘴上更绝对，而是你当前所处的场景条件。",
                    onScreenText: "横向对齐：看清前提边界",
                    soundEffect: "柔和铺底音乐渐强",
                    pauseAfterSeconds: 0.28
                )
            )

            if template == .bilibiliKnowledge3Min {
                let deepPoints = extractKeySentences(
                    from: source.finalConclusion ?? source.viewpoints.map(\.rawText).joined(separator: "\n"),
                    limit: 3,
                    maxCharsPerSentence: 88
                )
                for (i, point) in deepPoints.enumerated() {
                    result.append(
                        ShortVideoShot(
                            role: .evidence,
                            framing: i.isMultiple(of: 2) ? .mediumCloseUp : .overShoulder,
                            visualPrompt: "第 \(i + 1) 章节进度条点亮，配合分点卡片逐步展开实操步骤",
                            spokenLine: "第\(chineseOrdinal(i + 1))个关键实操点：\(point)。这一点很多人容易忽略，但放进真实场景里最能拉开差距。",
                            onScreenText: "实操拆解 0\(i + 1)",
                            soundEffect: "章节提示叮声",
                            pauseAfterSeconds: 0.30
                        )
                    )
                }
            }
        }

        return result
    }

    private static func buildSingleAnswerBodyShots(
        topic: String,
        source: ShortVideoSourceInput,
        template: ShortVideoTemplate
    ) -> [ShortVideoShot] {
        let raw = nonEmpty(source.singleAnswer, fallback: source.finalConclusion ?? topic)
        let targetPoints: Int
        let maxCharsPerPoint: Int
        switch template {
        case .burst15s:
            targetPoints = 2
            maxCharsPerPoint = 26
        case .tips45s:
            targetPoints = 3
            maxCharsPerPoint = 48
        case .deepReview90s:
            targetPoints = 5
            maxCharsPerPoint = 66
        case .bilibiliKnowledge3Min:
            targetPoints = 7
            maxCharsPerPoint = 92
        }

        var sentences = extractKeySentences(from: raw, limit: targetPoints, maxCharsPerSentence: maxCharsPerPoint)
        if sentences.isEmpty {
            sentences = ["先把核心问题拆成可验证的步骤，避免凭直觉盲目决策。"]
        }

        var shots: [ShortVideoShot] = []
        for (idx, sentence) in sentences.enumerated() {
            let role: ShortVideoShotRole
            let framing: ShortVideoCameraFraming
            let prefix: String
            if idx == 0 {
                role = .setup
                framing = .mediumCloseUp
                prefix = template == .burst15s ? "真相很扎心：" : "先说第一个核心认知："
            } else if idx == 1 {
                role = .clash
                framing = .closeUp
                prefix = template == .burst15s ? "关键反转在这里：" : "但很多人踩坑就在第二步："
            } else {
                role = .evidence
                framing = idx.isMultiple(of: 2) ? .bRollInsert : .mediumShot
                prefix = "第\(chineseOrdinal(idx + 1))点更关键："
            }

            shots.append(
                ShortVideoShot(
                    role: role,
                    framing: framing,
                    visualPrompt: framing.shootingTip,
                    spokenLine: "\(prefix)\(sentence)",
                    onScreenText: deriveOnScreenText(from: sentence),
                    soundEffect: defaultSoundEffect(for: role),
                    pauseAfterSeconds: 0.25
                )
            )
        }
        return shots
    }

    private static func buildTakeawayShot(
        topic: String,
        source: ShortVideoSourceInput,
        template: ShortVideoTemplate
    ) -> ShortVideoShot {
        let conclusionSeed = nonEmpty(
            source.finalConclusion,
            fallback: source.consensusSummary ?? source.singleAnswer ?? topic
        )
        let coreLine = firstOralSentence(from: conclusionSeed, maxChars: template == .burst15s ? 28 : 48)
        let spoken: String
        if template == .burst15s {
            spoken = "一句话记住：\(coreLine)！学会的点个赞，下次不踩坑。"
        } else {
            spoken = "最后给你一句话结论，直接抄走：\(coreLine)。"
        }

        return ShortVideoShot(
            role: .takeaway,
            framing: .closeUp,
            visualPrompt: "镜头稳稳推回近景，人物放慢语速重音吐字，画面中央打出金句高亮卡",
            spokenLine: spoken,
            onScreenText: "一句话结论",
            soundEffect: "音乐收束重音 + 印章定格音效",
            pauseAfterSeconds: 0.28
        )
    }

    private static func buildCTAShot(
        topic: String,
        platform: ShortVideoPlatform,
        template: ShortVideoTemplate
    ) -> ShortVideoShot {
        let shortTopic = conciseTopicPhrase(topic, maxChars: 12)
        let spoken: String
        let onScreen: String
        switch platform {
        case .bilibili:
            spoken = "如果这期关于「\(shortTopic)」的多视角拆解对你有启发，别忘了点赞投币一键三连！你在评论区告诉我，你更支持哪一派观点？"
            onScreen = "一键三连 · 评论区站队"
        case .wechatChannels:
            spoken = "觉得这条干货讲透了，点个小红心收藏起来，转发给身边也在纠结「\(shortTopic)」的朋友。"
            onScreen = "点赞收藏 · 转发给朋友"
        case .reels:
            spoken = "先点保存留着随时回看！评论区打下你的选择，下期我们继续用多模型实测拆解。"
            onScreen = "Save & 评论区见"
        case .douyin:
            spoken = "你更站在哪一边？评论区打出你的答案，点个关注，下期继续带你用 AI 拆穿更多反常识真相！"
            onScreen = "评论区站队 · 点赞关注"
        }

        return ShortVideoShot(
            role: .cta,
            framing: .mediumShot,
            visualPrompt: "人物微笑指向屏幕下方评论区方向，右侧滑出关注与收藏动效提示",
            spokenLine: spoken,
            onScreenText: onScreen,
            soundEffect: "轻快尾奏淡出",
            pauseAfterSeconds: 0.0
        )
    }

    // MARK: - 文本清洗与解析工具

    /// 剥离 Markdown 语法、HTML 注释、LaTeX 公式符号与引用脚注，还原适合口播朗读与字幕导出的干净纯文本。
    static func stripMarkdown(_ raw: String) -> String {
        var text = SocialTextSanitizer.stripHTMLCommentsAndTags(raw, preserveLineBreaks: true)
        text = SocialTextSanitizer.stripFootnotes(text)
        // 表格管道行转自然口播句（跳过分隔行）
        text = SocialTextSanitizer.convertMarkdownTables(text, bulletPrefix: "")
        // 移除代码块围栏
        text = text.replacingOccurrences(of: "```[a-zA-Z0-9_-]*", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "```", with: " ")
        // Markdown 链接 [文字](url) -> 文字
        text = text.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
        // 行内 LaTeX 转 Unicode 可读表达（保护货币金额 $20）
        text = SocialTextSanitizer.humanizeLaTeX(text)
        // 行首标题/引用/无序列表符
        text = text.replacingOccurrences(of: #"(?m)^\s{0,3}(?:#{1,6}\s+|>\s+|[-*+•]\s+|\d+\.\s+)"#, with: "", options: .regularExpression)
        // 粗体/斜体/行内代码
        text = text.replacingOccurrences(of: #"[*_`~]+"#, with: "", options: .regularExpression)
        // 多余空白收敛
        text = text.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\n{2,}"#, with: "\n", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 提取第一句适合口播的短句。
    static func firstOralSentence(from raw: String, maxChars: Int = 44) -> String {
        let cleaned = stripMarkdown(raw)
        let parts = splitRawSentences(cleaned)
        let candidate = parts.first(where: { $0.count >= 6 }) ?? cleaned
        return cleanSpokenClause(candidate, maxChars: maxChars)
    }

    /// 从正文按自然句切分并抽取最具信息密度的核心观点句。
    private static func extractKeySentences(
        from raw: String,
        limit: Int,
        maxCharsPerSentence: Int
    ) -> [String] {
        let cleaned = stripMarkdown(raw)
        let rawSentences = splitRawSentences(cleaned)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 6 }

        var unique: [String] = []
        for s in rawSentences {
            let trimmed = cleanSpokenClause(s, maxChars: maxCharsPerSentence)
            if !trimmed.isEmpty && !unique.contains(trimmed) {
                unique.append(trimmed)
            }
            if unique.count >= limit { break }
        }
        return unique
    }

    private static func extractDetailParagraph(from raw: String, fallback: String, maxChars: Int) -> String {
        let sentences = extractKeySentences(from: raw, limit: 2, maxCharsPerSentence: maxChars)
        if !sentences.isEmpty {
            return cleanSpokenClause(sentences.joined(separator: "，"), maxChars: maxChars)
        }
        return cleanSpokenClause(fallback, maxChars: maxChars)
    }

    private static func splitRawSentences(_ text: String) -> [String] {
        var result: [String] = []
        var buffer = ""
        let breakers: Set<Character> = ["。", "！", "!", "？", "?", "；", ";", "\n"]
        for ch in text {
            if breakers.contains(ch) {
                let s = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty { result.append(s) }
                buffer = ""
            } else {
                buffer.append(ch)
            }
        }
        let tail = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { result.append(tail) }
        return result
    }

    private static func cleanSpokenClause(_ text: String, maxChars: Int) -> String {
        let stripped = stripMarkdown(text)
            .replacingOccurrences(of: "\n", with: "，")
            .trimmingCharacters(in: CharacterSet(charactersIn: " 。，,、；;：:！？!?\"'“”"))
        guard stripped.count > maxChars, maxChars > 4 else { return stripped }
        let prefix = String(stripped.prefix(maxChars))
        if let cutIdx = prefix.lastIndex(where: { $0 == "，" || $0 == "," || $0 == "、" || $0 == " " }),
           prefix.distance(from: prefix.startIndex, to: cutIdx) >= maxChars / 2 {
            return String(prefix[..<cutIdx])
        }
        return prefix
    }

    private static func normalizeTopic(_ raw: String) -> String {
        let s = stripMarkdown(raw)
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? "AI 实测话题" : s
    }

    private static func conciseTopicPhrase(_ topic: String, maxChars: Int) -> String {
        let cleaned = topic.trimmingCharacters(in: CharacterSet(charactersIn: " ？?！!。，,：:"))
        guard cleaned.count > maxChars else { return cleaned }
        return String(cleaned.prefix(maxChars))
    }

    private static func deriveOnScreenText(from spoken: String) -> String {
        let cleaned = spoken.trimmingCharacters(in: CharacterSet(charactersIn: " 。，,！!？?"))
        if cleaned.count <= 10 { return cleaned }
        return String(cleaned.prefix(10))
    }

    private static func defaultSoundEffect(for role: ShortVideoShotRole) -> String {
        switch role {
        case .hook:     return "咔嚓转场 + 重音 Drop"
        case .setup:    return "轻快节奏铺底"
        case .clash:    return "反转切屏 Whoosh"
        case .evidence: return "关键词弹出 Pop"
        case .takeaway: return "定格印章重音"
        case .cta:      return "轻快尾奏淡出"
        }
    }

    private static func parseShotRole(_ raw: String?, index: Int, total: Int) -> ShortVideoShotRole {
        let norm = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch norm {
        case "hook", "开场", "钩子": return .hook
        case "setup", "铺垫", "痛点": return .setup
        case "clash", "conflict", "交锋", "对撞": return .clash
        case "evidence", "detail", "论据", "干货": return .evidence
        case "takeaway", "conclusion", "结论": return .takeaway
        case "cta", "ending", "互动", "收尾": return .cta
        default:
            if index == 0 { return .hook }
            if index == total - 1 { return .cta }
            if index == total - 2 { return .takeaway }
            return .clash
        }
    }

    private static func parseFraming(_ raw: String?, role: ShortVideoShotRole) -> ShortVideoCameraFraming {
        let norm = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch norm {
        case "extremecloseup", "大特写": return .extremeCloseUp
        case "closeup", "近景特写", "特写": return .closeUp
        case "mediumcloseup", "中近景": return .mediumCloseUp
        case "mediumshot", "中景": return .mediumShot
        case "splitcomparison", "双屏对比": return .splitComparison
        case "brollinsert", "b-roll", "录屏": return .bRollInsert
        case "overshoulder", "桌面俯拍": return .overShoulder
        default:
            switch role {
            case .hook:     return .extremeCloseUp
            case .clash:    return .splitComparison
            case .evidence: return .bRollInsert
            case .takeaway: return .closeUp
            default:        return .mediumCloseUp
            }
        }
    }

    private static func extractJSONObjectString(from raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let fenceStart = s.range(of: "```json", options: .caseInsensitive) {
            s = String(s[fenceStart.upperBound...])
            if let fenceEnd = s.range(of: "```") {
                s = String(s[..<fenceEnd.lowerBound])
            }
        } else if let fenceStart = s.range(of: "```") {
            s = String(s[fenceStart.upperBound...])
            if let fenceEnd = s.range(of: "```") {
                s = String(s[..<fenceEnd.lowerBound])
            }
        }
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = s.firstIndex(of: "{"), let last = s.lastIndex(of: "}"), first <= last {
            return String(s[first...last])
        }
        return s
    }

    private static func truncateText(_ text: String, maxChars: Int) -> String {
        guard text.count > maxChars, maxChars > 0 else { return text }
        return String(text.prefix(maxChars)) + "…"
    }

    private static func nonEmpty(_ candidate: String?, fallback: String) -> String {
        let trimmed = (candidate ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }

    private static func chineseOrdinal(_ n: Int) -> String {
        switch n {
        case 1: return "一"
        case 2: return "二"
        case 3: return "三"
        case 4: return "四"
        case 5: return "五"
        case 6: return "六"
        case 7: return "七"
        case 8: return "八"
        case 9: return "九"
        case 10: return "十"
        default: return "\(n)"
        }
    }
}

// MARK: - 剪映 / Premiere / Final Cut Pro 标准 SRT & WebVTT 时间轴字幕导出

/// 支持导出的标准时间轴字幕格式。
enum ShortVideoSubtitleFormat: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case srt
    case vtt

    var id: String { rawValue }

    var fileExtension: String { rawValue }

    var displayName: String {
        switch self {
        case .srt: return "SRT 字幕（剪映 / Premiere / FCP）"
        case .vtt: return "WebVTT 字幕（网页 / YouTube / B 站）"
        }
    }

    var shortLabel: String {
        switch self {
        case .srt: return ".srt"
        case .vtt: return ".vtt"
        }
    }
}

/// 呼吸短句断行与时间轴字幕导出配置。
struct ShortVideoSubtitleOptions: Codable, Hashable, Sendable {
    /// 单行字幕最大等效汉字数（默认 14 汉字，严防 9:16 竖屏字幕换行或遮挡画面主体）。
    var maxChineseCharsPerLine: Int
    /// 是否按剪映/短视频规范剥离字幕句尾逗号、句号、分号（保留问号与感叹号）。
    var stripTrailingSoftPunctuation: Bool
    /// 单条字幕保底展示时长（秒），避免一闪而过。
    var minimumCueDuration: TimeInterval
    /// 是否在多模型交锋镜头的字幕前加 `[模型名] ` 标签（默认关闭保持画面清爽）。
    var includeSpeakerPrefix: Bool

    static let `default` = ShortVideoSubtitleOptions()

    init(
        maxChineseCharsPerLine: Int = 14,
        stripTrailingSoftPunctuation: Bool = true,
        minimumCueDuration: TimeInterval = 0.45,
        includeSpeakerPrefix: Bool = false
    ) {
        self.maxChineseCharsPerLine = max(6, min(28, maxChineseCharsPerLine))
        self.stripTrailingSoftPunctuation = stripTrailingSoftPunctuation
        self.minimumCueDuration = max(0.2, min(1.5, minimumCueDuration))
        self.includeSpeakerPrefix = includeSpeakerPrefix
    }
}

extension ShortVideoScriptService {

    // MARK: - 3. 呼吸短句自动断行（单行 ≤14 汉字防遮挡）

    /// 将口播台词按自然呼吸气口切分为适合短视频大字字幕的短句数组：
    /// - 优先在强句末（。！？；）与次停顿（，、：）处切分；
    /// - 超过单行限宽（默认 14 等效汉字）时在自然连词或均衡中点切分，绝不把英文单词或数字从中间腰斩；
    /// - 合并过短相邻气口碎片（前提是不越过限宽），避免出现孤零零的 1~2 字字幕。
    static func splitIntoBreathPhrases(
        _ spokenLine: String,
        options: ShortVideoSubtitleOptions = .default
    ) -> [String] {
        let cleaned = stripMarkdown(spokenLine)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }

        let maxWidth = Double(options.maxChineseCharsPerLine)

        // 第一步：按强标点拆成主句（保留 ？! 情绪标点）
        struct RawClause {
            var text: String
            var endedStrong: Bool
        }

        let strongEnders: Set<Character> = ["。", "！", "!", "？", "?", "；", ";", "\n"]
        let softBreakers: Set<Character> = ["，", ",", "、", "：", ":", "—", "–"]
        let keepPunctuation: Set<Character> = ["？", "?", "！", "!"]

        var majorClauses: [RawClause] = []
        var buffer = ""
        for ch in cleaned {
            if strongEnders.contains(ch) {
                if keepPunctuation.contains(ch) {
                    buffer.append(ch)
                }
                let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    majorClauses.append(RawClause(text: trimmed, endedStrong: true))
                }
                buffer = ""
            } else {
                buffer.append(ch)
            }
        }
        let tailMajor = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tailMajor.isEmpty {
            majorClauses.append(RawClause(text: tailMajor, endedStrong: true))
        }

        // 第二步：每个主句再按次停顿拆成呼吸短语，并合并过短相邻段（不越过 maxWidth）
        var breathPieces: [String] = []
        for major in majorClauses {
            var subClauses: [String] = []
            var subBuf = ""
            let chars = Array(major.text)
            for (idx, ch) in chars.enumerated() {
                // 数字千分位逗号不切（如 1,000）
                let isNumericComma = (ch == ",")
                    && idx > 0
                    && idx + 1 < chars.count
                    && SpeechDurationEstimator.isASCIIDigit(chars[idx - 1])
                    && SpeechDurationEstimator.isASCIIDigit(chars[idx + 1])

                if softBreakers.contains(ch) && !isNumericComma {
                    let piece = sanitizeCueFragment(subBuf, stripTrailingSoft: options.stripTrailingSoftPunctuation)
                    if !piece.isEmpty { subClauses.append(piece) }
                    subBuf = ""
                } else {
                    subBuf.append(ch)
                }
            }
            let lastSub = sanitizeCueFragment(subBuf, stripTrailingSoft: options.stripTrailingSoftPunctuation)
            if !lastSub.isEmpty { subClauses.append(lastSub) }

            // 合并同一主句内相邻短碎片（例如 "其实" + "没那么复杂" -> "其实没那么复杂"）
            var merged: [String] = []
            for piece in subClauses {
                if let prev = merged.last,
                   !prev.hasSuffix("？"), !prev.hasSuffix("?"), !prev.hasSuffix("！"), !prev.hasSuffix("!") {
                    let prevWidth = SpeechDurationEstimator.visualChineseWidth(of: prev)
                    let pieceWidth = SpeechDurationEstimator.visualChineseWidth(of: piece)
                    let sep = needsSpaceBetween(prev, piece) ? " " : ""
                    let sepWidth = sep.isEmpty ? 0.0 : 0.25
                    if (prevWidth <= 5.0 || pieceWidth <= 4.0) && (prevWidth + sepWidth + pieceWidth) <= maxWidth {
                        merged[merged.count - 1] = prev + sep + piece
                        continue
                    }
                }
                merged.append(piece)
            }

            // 第三步：对仍超出单行限宽的长句按原子词元均衡切分
            for piece in merged {
                let wrapped = wrapLongPhrase(piece, maxWidth: maxWidth, stripTrailingSoft: options.stripTrailingSoftPunctuation)
                breathPieces.append(contentsOf: wrapped)
            }
        }

        return breathPieces.filter { !$0.isEmpty }
    }

    // MARK: - 4. 毫秒级时间轴对齐与 SRT / WebVTT 导出

    /// 按各分镜起止时间与口播真实语速权重，为全片生成严格单调、零重叠、毫秒级对齐的 `SubtitleCue` 列表。
    static func buildSubtitleCues(
        for project: ShortVideoScriptProject,
        options: ShortVideoSubtitleOptions = .default
    ) -> [SubtitleCue] {
        guard !project.shots.isEmpty else { return [] }
        let timelineShots = SpeechDurationEstimator.recalculateTimeline(shots: project.shots, pace: project.pace)
        var cues: [SubtitleCue] = []
        var nextIndex = 1
        var previousEndMs = 0

        for shot in timelineShots {
            let phrases = splitIntoBreathPhrases(shot.spokenLine, options: options)
            guard !phrases.isEmpty else { continue }

            let rawStartMs = max(previousEndMs, milliseconds(from: shot.startSeconds))
            let rawEndMs = max(rawStartMs + 200, milliseconds(from: shot.endSeconds))
            let shotSpanMs = rawEndMs - rawStartMs

            let weights: [Double] = phrases.map { phrase in
                let est = SpeechDurationEstimator.analyze(phrase, pace: project.pace).totalSeconds
                return max(0.25, est)
            }
            let totalWeight = weights.reduce(0, +)

            var cursorMs = rawStartMs
            let minCueMs = min(
                milliseconds(from: options.minimumCueDuration),
                max(120, shotSpanMs / max(1, phrases.count))
            )

            for (idx, phrase) in phrases.enumerated() {
                let remainingCues = phrases.count - idx - 1
                let cueEndMs: Int
                if idx == phrases.count - 1 {
                    cueEndMs = rawEndMs
                } else {
                    let proportional = Int((Double(shotSpanMs) * (weights[idx] / totalWeight)).rounded())
                    let maxAllowedEnd = rawEndMs - remainingCues * minCueMs
                    let candidate = cursorMs + max(minCueMs, proportional)
                    cueEndMs = max(cursorMs + 100, min(maxAllowedEnd, candidate))
                }

                let finalText: String
                if options.includeSpeakerPrefix, let tag = shot.speakerTag, !tag.isEmpty, idx == 0 {
                    finalText = "[\(tag)] \(phrase)"
                } else {
                    finalText = phrase
                }

                cues.append(
                    SubtitleCue(
                        index: nextIndex,
                        shotIndex: shot.index,
                        startSeconds: Double(cursorMs) / 1000.0,
                        endSeconds: Double(cueEndMs) / 1000.0,
                        text: finalText,
                        speakerTag: shot.speakerTag
                    )
                )
                nextIndex += 1
                cursorMs = cueEndMs
                previousEndMs = cueEndMs
            }
        }

        return cues
    }

    /// 格式化标准 SubRip (SRT) 毫秒时间码：`HH:MM:SS,mmm`（如 `00:00:03,200`）。
    static func formatSRTTimecode(_ seconds: TimeInterval) -> String {
        formatTimecode(seconds, millisecondSeparator: ",")
    }

    /// 格式化标准 WebVTT 毫秒时间码：`HH:MM:SS.mmm`（如 `00:00:03.200`）。
    static func formatVTTTimecode(_ seconds: TimeInterval) -> String {
        formatTimecode(seconds, millisecondSeparator: ".")
    }

    /// 导出剪映 / Premiere / Final Cut Pro 可直接导入对齐的标准 `.srt` 字幕全文。
    static func exportSRT(
        project: ShortVideoScriptProject,
        options: ShortVideoSubtitleOptions = .default
    ) -> String {
        let cues = buildSubtitleCues(for: project, options: options)
        return renderSRT(from: cues)
    }

    /// 由给定 `SubtitleCue` 数组渲染标准 `.srt` 文本。
    static func renderSRT(from cues: [SubtitleCue]) -> String {
        guard !cues.isEmpty else { return "" }
        let blocks: [String] = cues.enumerated().map { idx, cue in
            let start = formatSRTTimecode(cue.startSeconds)
            let end = formatSRTTimecode(cue.endSeconds)
            return "\(idx + 1)\n\(start) --> \(end)\n\(cue.text)"
        }
        return blocks.joined(separator: "\n\n") + "\n"
    }

    /// 导出标准 `.vtt` (WebVTT) 时间轴字幕全文。
    static func exportWebVTT(
        project: ShortVideoScriptProject,
        options: ShortVideoSubtitleOptions = .default
    ) -> String {
        let cues = buildSubtitleCues(for: project, options: options)
        return renderWebVTT(from: cues, title: project.title)
    }

    /// 由给定 `SubtitleCue` 数组渲染标准 `WEBVTT` 文本。
    static func renderWebVTT(from cues: [SubtitleCue], title: String? = nil) -> String {
        var lines: [String] = ["WEBVTT"]
        if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            lines.append("NOTE \(title)")
        }
        lines.append("")
        for (idx, cue) in cues.enumerated() {
            let start = formatVTTTimecode(cue.startSeconds)
            let end = formatVTTTimecode(cue.endSeconds)
            lines.append("\(idx + 1)")
            lines.append("\(start) --> \(end)")
            lines.append(cue.text)
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    /// 统一入口按指定格式导出字幕文本。
    static func exportSubtitle(
        project: ShortVideoScriptProject,
        format: ShortVideoSubtitleFormat,
        options: ShortVideoSubtitleOptions = .default
    ) -> String {
        switch format {
        case .srt: return exportSRT(project: project, options: options)
        case .vtt: return exportWebVTT(project: project, options: options)
        }
    }

    /// 一键保存 `.srt` 或 `.vtt` 字幕文件到本地目录，供剪映 / Final Cut Pro / Premiere 直接拖拽导入字幕轨。
    @discardableResult
    static func saveSubtitleFile(
        project: ShortVideoScriptProject,
        format: ShortVideoSubtitleFormat = .srt,
        options: ShortVideoSubtitleOptions = .default,
        directory: URL? = nil
    ) throws -> URL {
        let content = exportSubtitle(project: project, format: format, options: options)
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ShortVideoScriptError.emptyShots
        }
        let targetDir = try resolveExportDirectory(explicit: directory)
        let stem = sanitizedExportFileStem(for: project.title)
        let fileURL = targetDir.appendingPathComponent("\(stem).\(format.fileExtension)")
        do {
            try Data(content.utf8).write(to: fileURL, options: .atomic)
            return fileURL
        } catch {
            throw ShortVideoScriptError.exportFailed(error.localizedDescription)
        }
    }

    /// 清洗导出文件名（保留中英文与数字，去除路径分隔符与非法符号）。
    static func sanitizedExportFileStem(for rawTitle: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let filtered = rawTitle
            .components(separatedBy: invalid)
            .joined(separator: "_")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ._"))
        let stem = filtered.isEmpty ? "kown_short_video" : String(filtered.prefix(48))
        return stem
    }

    static func resolveExportDirectory(explicit: URL?) throws -> URL {
        let dir = explicit ?? Platform.userDocumentsDir.appendingPathComponent("KownShortVideos", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir
        } catch {
            throw ShortVideoScriptError.exportFailed("无法创建导出目录：\(error.localizedDescription)")
        }
    }

    // MARK: - 字幕断行与时间码私有辅助

    private static func milliseconds(from seconds: TimeInterval) -> Int {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return Int((seconds * 1000.0).rounded())
    }

    private static func formatTimecode(_ seconds: TimeInterval, millisecondSeparator: String) -> String {
        let totalMs = milliseconds(from: seconds)
        let ms = totalMs % 1000
        let totalSecs = totalMs / 1000
        let secs = totalSecs % 60
        let mins = (totalSecs / 60) % 60
        let hours = totalSecs / 3600
        return String(format: "%02d:%02d:%02d%@%03d", hours, mins, secs, millisecondSeparator, ms)
    }

    private static func sanitizeCueFragment(_ raw: String, stripTrailingSoft: Bool) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // 去掉开头的孤立软标点
        let leadingTrim = CharacterSet(charactersIn: " ，,、。；;：:—–")
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        while let first = s.first, first.unicodeScalars.allSatisfy({ leadingTrim.contains($0) }) {
            s.removeFirst()
        }
        if stripTrailingSoft {
            let trailingSoft = CharacterSet(charactersIn: " ，,、。；;：:—–")
            while let last = s.last, last.unicodeScalars.allSatisfy({ trailingSoft.contains($0) }) {
                s.removeLast()
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func needsSpaceBetween(_ lhs: String, _ rhs: String) -> Bool {
        guard let last = lhs.last, let first = rhs.first else { return false }
        let lhsASCII = SpeechDurationEstimator.isASCIILetter(last) || SpeechDurationEstimator.isASCIIDigit(last)
        let rhsASCII = SpeechDurationEstimator.isASCIILetter(first) || SpeechDurationEstimator.isASCIIDigit(first)
        return lhsASCII && rhsASCII
    }

    /// 将单句拆成原子词元（每个汉字为一个原子，连续英文词/数字如 `GPT-4o`、`99.8%` 为不可分割原子）。
    private static func tokenizeForWrapping(_ text: String) -> [String] {
        var tokens: [String] = []
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch.isWhitespace {
                i += 1
                continue
            }
            if SpeechDurationEstimator.isASCIILetter(ch) || SpeechDurationEstimator.isASCIIDigit(ch) {
                var word = String(ch)
                var j = i + 1
                while j < chars.count {
                    let c = chars[j]
                    if SpeechDurationEstimator.isASCIILetter(c)
                        || SpeechDurationEstimator.isASCIIDigit(c)
                        || c == "-" || c == "_" || c == "'" || c == "%" || c == "+" {
                        word.append(c)
                        j += 1
                    } else if c == "." && j + 1 < chars.count &&
                                (SpeechDurationEstimator.isASCIILetter(chars[j + 1]) || SpeechDurationEstimator.isASCIIDigit(chars[j + 1])) {
                        word.append(c)
                        j += 1
                    } else {
                        break
                    }
                }
                tokens.append(word)
                i = j
            } else {
                // 闭合引号/右括号/末尾感叹号尽量附着在前一 token 上避免孤立在行首
                let attachToPrev: Set<Character> = ["”", "」", "》", ")", "）", "？", "?", "！", "!"]
                if attachToPrev.contains(ch), !tokens.isEmpty {
                    tokens[tokens.count - 1].append(ch)
                } else {
                    tokens.append(String(ch))
                }
                i += 1
            }
        }
        return tokens
    }

    /// 将超过单行限宽的长句切分为视觉宽度均 ≤ `maxWidth` 的均衡呼吸短句。
    private static func wrapLongPhrase(
        _ phrase: String,
        maxWidth: Double,
        stripTrailingSoft: Bool
    ) -> [String] {
        let totalWidth = SpeechDurationEstimator.visualChineseWidth(of: phrase)
        if totalWidth <= maxWidth {
            return [phrase]
        }

        let tokens = tokenizeForWrapping(phrase)
        guard tokens.count > 1 else { return [phrase] }

        // 计算目标行数与每行理想均衡宽度（防止前面塞满 14 字、最后孤零零剩 2 字）
        let estimatedLines = max(2, Int(ceil(totalWidth / maxWidth)))
        let balancedTarget = min(maxWidth, max(maxWidth * 0.68, totalWidth / Double(estimatedLines) + 1.0))
        let breakLeadChars: Set<String> = ["但", "却", "而", "并", "或", "就", "把", "让", "在", "从", "对", "跟", "比", "其", "因", "所", "如", "直", "结", "连"]
        // 避免虚词/介词/助词悬空留在行尾破坏中文口播自然语流（如 "...把 / 隔夜米饭" -> "... / 把隔夜米饭"）
        let avoidTrailingParticles: Set<String> = ["的", "地", "得", "把", "被", "在", "对", "和", "与", "让", "将", "向", "给", "从", "比", "跟", "很", "更", "最", "不", "也", "都", "就", "连", "「", "“", "（", "("]

        var lines: [String] = []
        var currentTokens: [String] = []
        var currentWidth: Double = 0

        for (idx, token) in tokens.enumerated() {
            let tokenWidth = SpeechDurationEstimator.visualChineseWidth(of: token)
            let needsSpace = currentTokens.last.map { needsSpaceBetween($0, token) } ?? false
            let spaceWidth = needsSpace ? 0.25 : 0.0
            let projected = currentWidth + spaceWidth + tokenWidth

            let remainingTokens = tokens[(idx)...]
            let remainingWidth = remainingTokens.reduce(0.0) { acc, t in
                acc + SpeechDurationEstimator.visualChineseWidth(of: t)
            }

            // 如果加入当前 token 超出绝对上限，或在接近均衡点且遇到自然连词开头时断行
            let exceedsHardLimit = !currentTokens.isEmpty && projected > maxWidth
            let goodNaturalBreak = !currentTokens.isEmpty
                && currentWidth >= balancedTarget * 0.82
                && remainingWidth >= 3.0
                && remainingWidth <= maxWidth * Double(estimatedLines - lines.count)
                && breakLeadChars.contains(token)

            if exceedsHardLimit || goodNaturalBreak {
                var carriedTokens: [String] = []
                if currentTokens.count >= 4,
                   let trailing = currentTokens.last,
                   avoidTrailingParticles.contains(trailing) {
                    let carriedWidth = SpeechDurationEstimator.visualChineseWidth(of: trailing)
                        + (needsSpaceBetween(trailing, token) ? 0.25 : 0.0)
                        + tokenWidth
                    if carriedWidth <= maxWidth {
                        carriedTokens.append(currentTokens.removeLast())
                    }
                }
                let lineText = joinTokens(currentTokens)
                let cleaned = sanitizeCueFragment(lineText, stripTrailingSoft: stripTrailingSoft)
                if !cleaned.isEmpty { lines.append(cleaned) }
                currentTokens = carriedTokens + [token]
                currentWidth = SpeechDurationEstimator.visualChineseWidth(of: joinTokens(currentTokens))
            } else {
                currentTokens.append(token)
                currentWidth = projected
            }
        }

        if !currentTokens.isEmpty {
            let tail = sanitizeCueFragment(joinTokens(currentTokens), stripTrailingSoft: stripTrailingSoft)
            if !tail.isEmpty {
                // 若最后一行只剩 1~2 字孤儿，尽量从上一行尾部借 2~3 字做视觉平衡（前提是都不超 maxWidth）
                if SpeechDurationEstimator.visualChineseWidth(of: tail) <= 2.5,
                   let prev = lines.last {
                    let combined = prev + (needsSpaceBetween(prev, tail) ? " " : "") + tail
                    if SpeechDurationEstimator.visualChineseWidth(of: combined) <= maxWidth {
                        lines[lines.count - 1] = combined
                    } else {
                        let prevTokens = tokenizeForWrapping(prev)
                        if prevTokens.count >= 5 {
                            let splitAt = prevTokens.count - 2
                            let newPrev = joinTokens(Array(prevTokens[..<splitAt]))
                            let newTail = joinTokens(Array(prevTokens[splitAt...]) + currentTokens)
                            if SpeechDurationEstimator.visualChineseWidth(of: newPrev) <= maxWidth,
                               SpeechDurationEstimator.visualChineseWidth(of: newTail) <= maxWidth {
                                lines[lines.count - 1] = newPrev
                                lines.append(newTail)
                            } else {
                                lines.append(tail)
                            }
                        } else {
                            lines.append(tail)
                        }
                    }
                } else {
                    lines.append(tail)
                }
            }
        }

        return lines
    }

    private static func joinTokens(_ tokens: [String]) -> String {
        var output = ""
        for token in tokens {
            if !output.isEmpty && needsSpaceBetween(output, token) {
                output.append(" ")
            }
            output.append(token)
        }
        return output
    }
}

// MARK: - 脚本 Markdown / SRT 双导出与视频发布简介标签包

/// 一键双导出产出包（Markdown 分镜脚本 + 标准 SRT/WebVTT 时间轴字幕 + 发布文案标签包）。
struct ShortVideoExportBundle: Equatable, Sendable {
    let markdownURL: URL
    let subtitleURL: URL
    let subtitleFormat: ShortVideoSubtitleFormat
    let markdownContent: String
    let subtitleContent: String
    let publishPack: ShortVideoPublishPack
}

extension ShortVideoScriptService {

    // MARK: - 5. 视频发布配套简介文案与热门标签包

    /// 根据工程主题、平台调性、分镜亮点与多模型来源一键生成视频发布简介、3 个标题、热门标签与置顶评论话术。
    static func generatePublishPack(for project: ShortVideoScriptProject) -> ShortVideoPublishPack {
        let platform = project.platform
        let cleanTopic = normalizeTopic(project.topic)
        let shortTopic = conciseTopicPhrase(cleanTopic, maxChars: 16)

        // 3 个可直接粘贴的视频标题（优先复用已打磨的封面大字）
        var titles = project.coverHeadlines
            .map { $0.mainTitle.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if titles.isEmpty {
            titles = [
                "别再凭感觉了！关于「\(shortTopic)」的真相",
                "多家 AI 同题实测：\(shortTopic) 到底听谁的？",
                "\(project.template.shortBadge) 讲透 \(shortTopic)：记住这一句就够"
            ]
        }

        // 提炼开场钩子 + 一句话核心结论
        let hookSummary = firstOralSentence(from: project.openingHook.spokenLine, maxChars: 42)
        let takeawayShot = project.shots.first(where: { $0.role == .takeaway }) ?? project.shots.last
        let takeawaySummary = takeawayShot.map { firstOralSentence(from: $0.spokenLine, maxChars: 48) } ?? ""
        let speakers = uniqueSpeakerTags(in: project.shots)

        var captionParts: [String] = []
        if !hookSummary.isEmpty {
            captionParts.append(hookSummary)
        }
        if !speakers.isEmpty {
            captionParts.append("本期同题交叉实测：\(speakers.joined(separator: " vs "))，把分歧点一次摊开讲透。")
        }
        if !takeawaySummary.isEmpty {
            captionParts.append("核心结论：\(takeawaySummary)")
        }

        switch platform {
        case .douyin:
            captionParts.append("你更认可哪一方观点？评论区打出你的选择，下期继续实测！")
        case .wechatChannels:
            captionParts.append("完整分镜与核心要点已整理在视频里，建议先点赞收藏，转发给有需要的朋友。")
        case .reels:
            captionParts.append("Save this for later & drop your pick in the comments! 评论区说说你会怎么选？")
        case .bilibili:
            captionParts.append("时间轴分镜与字幕已同步对齐，觉得有启发欢迎点赞投币一键三连，弹幕和评论区一起讨论！")
        }

        let rawCaption = captionParts.joined(separator: "\n")
        let caption = rawCaption.count > platform.maxCaptionLength
            ? String(rawCaption.prefix(max(40, platform.maxCaptionLength - 1))) + "…"
            : rawCaption

        let hashtags = buildPlatformHashtags(for: project, speakers: speakers)
        let pinnedComment = buildPinnedComment(for: project, shortTopic: shortTopic, speakers: speakers)
        let tips = buildPlatformTips(for: project)

        return ShortVideoPublishPack(
            platform: platform,
            titleOptions: Array(titles.prefix(3)),
            caption: caption,
            hashtags: hashtags,
            pinnedComment: pinnedComment,
            platformTips: tips
        )
    }

    // MARK: - 6. 脚本 Markdown 导出与 Markdown + SRT/VTT 一键双导出

    /// 导出可直接交付拍摄与剪辑团队的完整 Markdown 分镜脚本（含封面方案、3s 钩子、结构化分镜表、纯口播稿与发布标签包）。
    static func exportMarkdown(
        project: ShortVideoScriptProject,
        includePublishPack: Bool = true
    ) -> String {
        let synced = project.recalculated()
        let metrics = synced.aggregateSpeechMetrics
        var lines: [String] = []

        lines.append("# \(synced.title)")
        lines.append("")
        lines.append("- **发布平台**：\(synced.platform.displayName)（\(synced.platform.aspectRatioLabel)）")
        lines.append("- **脚本模板**：\(synced.template.displayName)（目标 \(Int(synced.template.targetDurationSeconds))s · 预计成片 \(synced.formattedTotalSecondsShort)）")
        lines.append("- **口播语速**：中文 \(Int(synced.pace.chineseCharsPerMinute)) 字/分 · 英文 \(Int(synced.pace.englishWordsPerMinute)) WPM（共 \(metrics.chineseCharCount) 汉字 / \(metrics.englishWordCount) 英文词）")
        if !synced.sourceSummary.isEmpty {
            lines.append("- **素材来源**：\(synced.sourceSummary)")
        }
        lines.append("")

        lines.append("## 封面大字备选（3 选 1）")
        lines.append("")
        for (idx, cover) in synced.coverHeadlines.enumerated() {
            let mark = cover.isSelected ? "✅ " : ""
            let sub = cover.subtitle.isEmpty ? "" : " —— \(cover.subtitle)"
            let badge = cover.badgeText.isEmpty ? "" : " `\(cover.badgeText)`"
            lines.append("\(idx + 1). \(mark)**[\(cover.styleLabel)]** \(cover.mainTitle)\(sub)\(badge)")
        }
        lines.append("")

        lines.append("## 黄金前 3 秒视听钩子")
        lines.append("")
        lines.append("- **开场台词**：\(synced.openingHook.spokenLine)")
        lines.append("- **画面首帧**：\(synced.openingHook.visualCue)")
        lines.append("- **屏幕花字**：\(synced.openingHook.onScreenTitle)")
        lines.append("- **音效节拍**：\(synced.openingHook.audioCue)")
        lines.append("")

        lines.append("## 结构化分镜脚本表")
        lines.append("")
        lines.append("| 镜号 | 起止秒数 | 角色 | 景别与画面提示 | 口播台词 | 屏幕花字 / 音效 |")
        lines.append("| --- | --- | --- | --- | --- | --- |")
        for shot in synced.shots {
            let roleCell = shot.speakerTag.map { "\(shot.role.displayName) (\($0))" } ?? shot.role.displayName
            let visualCell = escapeMarkdownTableCell(shot.framingAndVisualSummary)
            let spokenCell = escapeMarkdownTableCell(shot.spokenLine)
            let overlayCell = escapeMarkdownTableCell(shot.overlayAndAudioSummary)
            lines.append("| 镜 \(shot.index) | `\(shot.preciseTimeRangeLabel)` | \(escapeMarkdownTableCell(roleCell)) | \(visualCell) | \(spokenCell) | \(overlayCell) |")
        }
        lines.append("")

        lines.append("## 完整纯口播提词稿")
        lines.append("")
        lines.append(synced.fullSpokenScript)
        lines.append("")

        if includePublishPack {
            let pack = synced.publishPack ?? generatePublishPack(for: synced)
            lines.append("## 视频发布简介与热门标签包（\(pack.platform.displayName)）")
            lines.append("")
            lines.append("### 推荐标题")
            for (idx, t) in pack.titleOptions.enumerated() {
                lines.append("\(idx + 1). \(t)")
            }
            lines.append("")
            lines.append("### 视频简介")
            lines.append(pack.caption)
            lines.append("")
            lines.append("### 热门话题标签")
            lines.append(pack.hashtags.joined(separator: " "))
            lines.append("")
            lines.append("### 置顶评论引导")
            lines.append("> \(pack.pinnedComment)")
            lines.append("")
        }

        return lines.joined(separator: "\n")
    }

    /// 保存完整 Markdown 脚本到本地目录。
    @discardableResult
    static func saveMarkdownFile(
        project: ShortVideoScriptProject,
        includePublishPack: Bool = true,
        directory: URL? = nil
    ) throws -> URL {
        guard !project.shots.isEmpty else {
            throw ShortVideoScriptError.emptyShots
        }
        let targetDir = try resolveExportDirectory(explicit: directory)
        let stem = sanitizedExportFileStem(for: project.title)
        let fileURL = targetDir.appendingPathComponent("\(stem)_分镜脚本.md")
        let content = exportMarkdown(project: project, includePublishPack: includePublishPack)
        do {
            try Data(content.utf8).write(to: fileURL, options: .atomic)
            return fileURL
        } catch {
            throw ShortVideoScriptError.exportFailed(error.localizedDescription)
        }
    }

    /// 一键同时导出「Markdown 分镜脚本 + 标准 SRT/WebVTT 字幕文件 + 发布标签包」。
    @discardableResult
    static func exportDualBundle(
        project: ShortVideoScriptProject,
        subtitleFormat: ShortVideoSubtitleFormat = .srt,
        subtitleOptions: ShortVideoSubtitleOptions = .default,
        directory: URL? = nil
    ) throws -> ShortVideoExportBundle {
        guard !project.shots.isEmpty else {
            throw ShortVideoScriptError.emptyShots
        }
        let pack = project.publishPack ?? generatePublishPack(for: project)
        var enriched = project
        enriched.publishPack = pack

        let mdContent = exportMarkdown(project: enriched, includePublishPack: true)
        let subContent = exportSubtitle(project: enriched, format: subtitleFormat, options: subtitleOptions)
        let mdURL = try saveMarkdownFile(project: enriched, includePublishPack: true, directory: directory)
        let subURL = try saveSubtitleFile(
            project: enriched,
            format: subtitleFormat,
            options: subtitleOptions,
            directory: directory
        )

        return ShortVideoExportBundle(
            markdownURL: mdURL,
            subtitleURL: subURL,
            subtitleFormat: subtitleFormat,
            markdownContent: mdContent,
            subtitleContent: subContent,
            publishPack: pack
        )
    }

    // MARK: - 发布标签包与 Markdown 转义私有辅助

    private static func uniqueSpeakerTags(in shots: [ShortVideoShot]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for shot in shots {
            guard let tag = shot.speakerTag?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !tag.isEmpty,
                  seen.insert(tag).inserted else { continue }
            result.append(tag)
        }
        return result
    }

    private static func buildPlatformHashtags(
        for project: ShortVideoScriptProject,
        speakers: [String]
    ) -> [String] {
        var candidates: [String] = []

        // 1. 平台核心流量标签
        switch project.platform {
        case .douyin:
            candidates.append(contentsOf: ["#AI工具", "#涨知识", "#干货分享", "#科技前沿"])
        case .wechatChannels:
            candidates.append(contentsOf: ["#AI实战", "#认知提升", "#实用干货", "#科技观察"])
        case .reels:
            candidates.append(contentsOf: ["#AITools", "#TechTips", "#Productivity", "#AI对比实测"])
        case .bilibili:
            candidates.append(contentsOf: ["#知识分享官", "#AI大模型", "#深度测评", "#科技猎手"])
        }

        // 2. 模板与多模型对决特色标签
        if speakers.count >= 2 {
            candidates.append("#多模型对比")
        }
        if project.template == .deepReview90s {
            candidates.append("#深度评测")
        } else if project.template == .bilibiliKnowledge3Min {
            candidates.append("#硬核科普")
        }

        // 3. 从主题与模型名抽取动态关键词标签
        for speaker in speakers.prefix(2) {
            let cleaned = speaker.replacingOccurrences(of: " ", with: "")
            if cleaned.count >= 2 && cleaned.count <= 14 {
                candidates.append("#\(cleaned)")
            }
        }
        for keyword in extractTopicKeywords(from: project.topic) {
            candidates.append("#\(keyword)")
        }

        // 去重并限制 6~8 个高相关标签
        var seen: Set<String> = []
        var tags: [String] = []
        for raw in candidates {
            let normalized = raw.hasPrefix("#") ? raw : "#\(raw)"
            if seen.insert(normalized.lowercased()).inserted {
                tags.append(normalized)
            }
            if tags.count >= 8 { break }
        }
        return tags
    }

    private static func extractTopicKeywords(from topic: String) -> [String] {
        let knownTerms = [
            "AI", "GPT", "Claude", "Gemini", "DeepSeek", "iPhone", "Swift",
            "编程", "效率", "职场", "创业", "健康", "饮食", "理财", "学习",
            "数据库", "架构", "大模型", "提词器", "短视频", "剪辑"
        ]
        let lower = topic.lowercased()
        var found: [String] = []
        for term in knownTerms {
            if lower.contains(term.lowercased()) {
                found.append(term)
            }
            if found.count >= 3 { break }
        }
        return found
    }

    private static func buildPinnedComment(
        for project: ShortVideoScriptProject,
        shortTopic: String,
        speakers: [String]
    ) -> String {
        if speakers.count >= 2 {
            return "投票时间！关于「\(shortTopic)」，你站 \(speakers[0]) 还是 \(speakers[1])？评论区扣 1 或 2，点赞最高的问题下期专门拆！"
        }
        return "关于「\(shortTopic)」你平时最常踩哪个坑？评论区告诉我，我把完整对照笔记发你～"
    }

    private static func buildPlatformTips(for project: ShortVideoScriptProject) -> [String] {
        [
            "画幅与节奏：\(project.platform.aspectRatioLabel) · \(project.platform.pacingTip)",
            "字幕对齐：导出的 .srt 已按单行 ≤14 汉字切分呼吸短句，直接拖入剪映 / Premiere 字幕轨即可自动对齐。",
            "封面与黄金 3 秒：封面大字与首镜花字保持强反差配色，前置镜头直视提词带录制减少眼神飘移。"
        ]
    }

    private static func escapeMarkdownTableCell(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
