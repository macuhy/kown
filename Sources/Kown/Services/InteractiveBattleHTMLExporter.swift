import Foundation

/// 单家参赛模型的轻量入参（供 2~4 模型全阵容盲测快速导出）。
struct BattleModelEntry: Identifiable, Equatable, Sendable {
    let id: String
    var displayName: String
    var modelName: String
    var responseText: String
    /// 该模型本轮响应耗时（毫秒，可选；揭晓后随身份一并展示）。
    var latencyMs: Int?
    /// 可选 token 用量。
    var tokenUsage: TurnTokenUsage?
    /// 可选自定义匿名代号（如 `"A"`、`"B"`、`"C"`、`"D"`）。
    var slotCode: String?

    init(
        id: String = UUID().uuidString,
        displayName: String,
        modelName: String = "",
        responseText: String,
        latencyMs: Int? = nil,
        tokenUsage: TurnTokenUsage? = nil,
        slotCode: String? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.modelName = modelName
        self.responseText = responseText
        self.latencyMs = latencyMs
        self.tokenUsage = tokenUsage
        self.slotCode = slotCode
    }
}

/// 互动对战分享页导出选项。
struct InteractiveBattleExportOptions: Equatable, Sendable {
    /// 默认打开即进入「盲测猜模型模式」：先隐去真实模型名阅读投票，再点击一键揭晓。
    var startInBlindMode: Bool
    /// SafeShare 导出脱敏配置（默认开启）。
    var sanitization: ExportSanitizationOptions
    /// 是否展示四维评分条（Council 投票 / Compare 裁判评分）。
    var includeScores: Bool
    /// 是否展示淘汰赛对阵图（Tournament 模式）。
    var includeBracket: Bool
    /// 可选自定义社媒预览卡元数据（未传时自动基于脱敏后的会话生成完整 OpenGraph / Twitter Card）。
    var shareMetadata: SocialShareMetadata?
    /// 是否在每轮顶部展示匿名版「一眼看结论」核心观点摘要（≥2 模型时生效）。
    var showGlanceSummary: Bool
    /// 可选各模型响应耗时（毫秒，key 为 providerID）。
    var modelLatenciesMs: [String: Int]
    /// 可选外部预精炼的「一眼看结论」摘要（key 为 Turn.id）。
    var glanceSummariesByTurnID: [UUID: GlanceVerdictSummary]
    /// 访客点击投票后是否自动流畅翻转揭晓全部模型真实身份、耗时指标与礼花动效。
    var autoRevealOnVote: Bool
    /// 是否内置纯前端 HTML5 Canvas「我的盲测评审战绩卡」一键生成下载与 Web Share 分享面板。
    var enableScorecardGenerator: Bool

    init(
        startInBlindMode: Bool = true,
        sanitization: ExportSanitizationOptions = ExportSanitizer.defaultOptions,
        includeScores: Bool = true,
        includeBracket: Bool = true,
        shareMetadata: SocialShareMetadata? = nil,
        showGlanceSummary: Bool = true,
        modelLatenciesMs: [String: Int] = [:],
        glanceSummariesByTurnID: [UUID: GlanceVerdictSummary] = [:],
        autoRevealOnVote: Bool = true,
        enableScorecardGenerator: Bool = true
    ) {
        self.startInBlindMode = startInBlindMode
        self.sanitization = sanitization
        self.includeScores = includeScores
        self.includeBracket = includeBracket
        self.shareMetadata = shareMetadata
        self.showGlanceSummary = showGlanceSummary
        self.modelLatenciesMs = modelLatenciesMs
        self.glanceSummariesByTurnID = glanceSummariesByTurnID
        self.autoRevealOnVote = autoRevealOnVote
        self.enableScorecardGenerator = enableScorecardGenerator
    }
}

/// 互动对战分享页导出结果。
struct InteractiveBattleExportResult: Equatable, Sendable {
    let html: String
    let sanitizationReport: ExportSanitizationReport
    let modelCount: Int
    let turnCount: Int
}

/// 零外部依赖、高颜值的单文件**互动对战分享 HTML 导出器**。
///
/// 专为 Compare / Council / Debate / Tournament（并优雅兼容其他模式）打造：
/// - **盲测猜模型模式**：读者先阅读匿名候选（模型 A / B / C…）并点击投票，再一键揭晓真实模型与裁判结论；
/// - **分栏 / 标签切换**：一键在并排对比与单模型专注阅读之间切换；
/// - **四维评分条**：可视化展示准确性、完整性、可执行性、清晰度与总分；
/// - **淘汰赛对阵图**：可视化展示 Tournament 逐轮晋级路径与冠军；
/// - **SafeShare 脱敏保护**：导出前自动经 `ExportSanitizer` 脱敏，页脚附带安全检查摘要。
enum InteractiveBattleHTMLExporter {

    /// 严格离线防 XSS CSP 护栏：允许单文件内联样式与受控交互脚本，禁止任意外链加载与网络外泄。
    static let contentSecurityPolicy =
        "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src data: blob:; font-src 'self' data:; connect-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none';"

    static func export(
        conversation: Conversation,
        options: InteractiveBattleExportOptions = InteractiveBattleExportOptions()
    ) -> InteractiveBattleExportResult {
        let (safeConv, initialReport) = SocialExportRedactor.sanitizeConversation(conversation, options: options.sanitization)
        var report = initialReport
        let titleRaw = safeConv.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = titleRaw.isEmpty ? "Kown 多模型对战分享" : titleRaw

        var resolvedMeta = options.shareMetadata ?? SocialShareMetadata.derive(from: safeConv, isBattle: true)
        if options.shareMetadata != nil, options.sanitization.enabled {
            let cleanTitle = SocialExportRedactor.sanitize(resolvedMeta.title, options: options.sanitization)
            let cleanDesc = SocialExportRedactor.sanitize(resolvedMeta.description, options: options.sanitization)
            resolvedMeta.title = cleanTitle.text
            resolvedMeta.description = cleanDesc.text
            report.merge(cleanTitle.report)
            report.merge(cleanDesc.report)
        }

        var uniqueModels = Set<String>()
        var turnsHTML = ""
        for (turnIndex, turn) in safeConv.turns.enumerated() {
            let ids = orderedIDs(turn)
            for pid in ids { uniqueModels.insert(modelDisplayName(pid, in: turn)) }
            turnsHTML += renderTurnSection(
                turn: turn,
                turnIndex: turnIndex,
                mode: safeConv.mode,
                options: options
            )
        }

        if turnsHTML.isEmpty {
            turnsHTML = """
            <section class="empty-card">
              <h2>暂无对战轮次</h2>
              <p>开始一次 Compare、Council、Debate 或 Tournament 对话后，即可生成互动对战分享页。</p>
            </section>
            """
        }

        let initialBodyClass = options.startInBlindMode ? "blind-active" : "revealed-active"
        let safeScript = MiniMarkdown.safeInlineScript(javascript)
        let battleScriptSig = GitHubPagesPublisher.scriptIntegrityToken(for: safeScript)
        let battleDataJSON = encodeBattleScorecardJSON(
            title: title,
            conversation: safeConv,
            modelCount: uniqueModels.count,
            options: options
        )
        let scorecardPanelHTML = options.enableScorecardGenerator
            ? renderScorecardPanelHTML(modelCount: uniqueModels.count)
            : ""
        let blindLineupBadge: String
        if uniqueModels.count == 4 {
            blindLineupBadge = "<span class=\"lineup-badge\">🎭 四个 AI 盲猜谁是谁</span>"
        } else if uniqueModels.count >= 2 {
            blindLineupBadge = "<span class=\"lineup-badge\">🎭 \(uniqueModels.count) 个 AI 盲猜谁是谁</span>"
        } else {
            blindLineupBadge = ""
        }
        let heroSubtitleText = uniqueModels.count >= 2
            ? "单文件离线互动对战页 · \(uniqueModels.count) 家模型匿名同台盲测，投出你的一票即刻翻转揭晓真实身份与耗时指标。"
            : "单文件离线互动对战页 · 先盲测阅读并投出你的一票，再点击揭晓模型真实身份与评分。"
        let html = """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="\(contentSecurityPolicy)">
        <meta name="generator" content="Kown Interactive Battle Exporter">
        <title>\(MiniMarkdown.escape(title)) · Kown 互动对战</title>
        \(resolvedMeta.renderMetaTags())
        <style>
        \(css)
        </style>
        </head>
        <body class="\(initialBodyClass)" data-mode="\(MiniMarkdown.escapeAttribute(safeConv.mode.rawValue))" data-blind-default="\(options.startInBlindMode ? "true" : "false")" data-auto-reveal="\(options.autoRevealOnVote ? "true" : "false")" data-model-count="\(uniqueModels.count)">
        <canvas id="kown-confetti-canvas" class="confetti-canvas" aria-hidden="true"></canvas>
        <header class="hero">
          <div class="hero-inner">
            <div class="badge-row">
              <span class="mode-badge">\(MiniMarkdown.escape(safeConv.mode.localizedDisplayName)) · \(MiniMarkdown.escape(safeConv.mode.displayName))</span>
              \(blindLineupBadge)
              <span class="meta-badge">\(safeConv.turns.count) 轮对战</span>
              <span class="meta-badge">\(uniqueModels.count) 个参赛模型</span>
              <span class="safeshare-badge">\(MiniMarkdown.escape(report.summaryText))</span>
            </div>
            <h1>\(MiniMarkdown.escape(title))</h1>
            <p class="hero-subtitle">\(heroSubtitleText)</p>
            <div class="toolbar">
              <button type="button" id="toggle-blind-btn" class="btn btn-primary" data-action="toggle-blind">
                \(options.startInBlindMode ? "🔓 揭晓模型身份" : "🎭 切回盲测猜模型模式")
              </button>
              <div class="layout-switch" role="group" aria-label="布局切换">
                <button type="button" class="btn btn-chip active" data-layout="split">分栏并排</button>
                <button type="button" class="btn btn-chip" data-layout="tabs">标签切换</button>
              </div>
              <span id="vote-tally" class="vote-tally">尚未投票 · 选择你更满意的回答</span>
            </div>
          </div>
        </header>

        <main class="container">
        \(turnsHTML)
        \(scorecardPanelHTML)
        </main>

        <footer class="footer">
          <p>由 <strong>Kown</strong> 生成 · 单文件零依赖互动对战页 · \(MiniMarkdown.escape(report.summaryText))</p>
        </footer>

        <script type="application/json" id="kown-battle-data">\(battleDataJSON)</script>
        <script data-kown-builtin="battle" data-kown-sig="\(battleScriptSig)">
        \(safeScript)
        </script>
        </body>
        </html>
        """

        return InteractiveBattleExportResult(
            html: html,
            sanitizationReport: report,
            modelCount: uniqueModels.count,
            turnCount: safeConv.turns.count
        )
    }

    static func html(
        for conversation: Conversation,
        options: InteractiveBattleExportOptions = InteractiveBattleExportOptions()
    ) -> String {
        export(conversation: conversation, options: options).html
    }

    /// 2~4（及更多）模型全阵容匿名盲测对战页快捷导出入口（向下兼容双模型对比）。
    static func exportLineup(
        title: String,
        prompt: String,
        entries: [BattleModelEntry],
        mode: ConversationMode = .compare,
        verdictWinnerID: String? = nil,
        verdictRationale: String? = nil,
        options: InteractiveBattleExportOptions = InteractiveBattleExportOptions()
    ) -> InteractiveBattleExportResult {
        var responses: [String: String] = [:]
        var snapshot: [String: ProviderConfig] = [:]
        var tokenUsage: [String: TurnTokenUsage] = [:]
        var panelOrder: [String] = []
        var mergedOptions = options

        for entry in entries {
            let pid = entry.id
            panelOrder.append(pid)
            responses[pid] = entry.responseText
            let uuid = UUID(uuidString: pid) ?? UUID()
            snapshot[pid] = ProviderConfig(
                id: uuid,
                displayName: entry.displayName,
                kind: .openAICompatible,
                model: entry.modelName
            )
            if let usage = entry.tokenUsage {
                tokenUsage[pid] = usage
            }
            if let latency = entry.latencyMs, latency > 0 {
                mergedOptions.modelLatenciesMs[pid] = latency
            }
        }

        let verdict: CompareVerdict? = verdictWinnerID.map { winnerID in
            CompareVerdict(
                winnerProviderID: winnerID,
                rationale: verdictRationale ?? ""
            )
        }

        let turn = Turn(
            prompt: prompt,
            systemPrompt: "",
            responses: responses,
            providerSnapshot: snapshot,
            panelOrder: panelOrder,
            tokenUsage: tokenUsage.isEmpty ? nil : tokenUsage,
            compareVerdict: verdict
        )
        let conv = Conversation(title: title, mode: mode, turns: [turn])
        return export(conversation: conv, options: mergedOptions)
    }

    // MARK: - Turn Rendering

    private static func renderTurnSection(
        turn: Turn,
        turnIndex: Int,
        mode: ConversationMode,
        options: InteractiveBattleExportOptions
    ) -> String {
        let ids = orderedIDs(turn)
        let aliases = aliasMap(for: ids)
        let slotCodes = slotCodeMap(for: ids)
        let fastestPID = fastestProviderID(in: ids, latencies: options.modelLatenciesMs)
        let winnerPID = resolvedTurnWinnerID(turn: turn)
        let winnerRealName = winnerPID.map { modelDisplayName($0, in: turn) } ?? ""
        let winnerAliasName = winnerPID.flatMap { aliases[$0] } ?? ""

        var html = """
        <section class="turn-card" data-turn-index="\(turnIndex)" data-roster-count="\(ids.count)" data-judge-winner-real="\(MiniMarkdown.escapeAttribute(winnerRealName))" data-judge-winner-alias="\(MiniMarkdown.escapeAttribute(winnerAliasName))">
          <div class="turn-header">
            <span class="turn-pill">第 \(turnIndex + 1) 轮</span>
            <span class="turn-mode">\(MiniMarkdown.escape(mode.localizedDisplayName))</span>
            \(ids.count >= 2 ? "<span class=\"roster-pill\">\(ids.count) 模型同台盲测</span>" : "")
          </div>
          <div class="prompt-box">
            <div class="prompt-label">提问</div>
            <div class="prompt-body">\(MiniMarkdown.toHTML(turn.prompt.isEmpty ? "_(空提问)_" : turn.prompt))</div>
          </div>
        """

        // 顶部可选：匿名版「一眼看结论」核心观点摘要（≥2 模型有回答时展示）
        if options.showGlanceSummary, ids.count >= 2,
           let glance = resolveGlanceSummary(for: turn, ids: ids, options: options) {
            html += renderGlanceSummary(
                glance: glance,
                turn: turn,
                ids: ids,
                aliases: aliases,
                startBlind: options.startInBlindMode
            )
        }

        // 投票揭晓提示条（访客投票翻转揭晓后由 JS 填充展示）
        html += """
          <div class="reveal-banner" data-reveal-banner="\(turnIndex)" hidden></div>
        """

        // Tabs bar (visible in tab layout)
        if !ids.isEmpty {
            html += "<div class=\"tab-strip\" role=\"tablist\">\n"
            for (idx, pid) in ids.enumerated() {
                let realName = modelDisplayName(pid, in: turn)
                let alias = aliases[pid] ?? "模型 \(idx + 1)"
                let activeClass = idx == 0 ? " active" : ""
                html += """
                  <button type="button" class="tab-btn\(activeClass)" data-tab-target="turn-\(turnIndex)-model-\(idx)">
                    <span class="model-name" data-real="\(MiniMarkdown.escapeAttribute(realName))" data-alias="\(MiniMarkdown.escapeAttribute(alias))">\(MiniMarkdown.escape(options.startInBlindMode ? alias : realName))</span>
                  </button>
                """
            }
            html += "</div>\n"

            // Response cards grid (2~4 模型全阵容自适应布局)
            let gridRosterClass = ids.count >= 2 && ids.count <= 4 ? " battle-grid-\(ids.count)" : ""
            html += "<div class=\"battle-grid\(gridRosterClass)\" data-layout-target data-roster-count=\"\(ids.count)\">\n"
            for (idx, pid) in ids.enumerated() {
                let realName = modelDisplayName(pid, in: turn)
                let alias = aliases[pid] ?? "模型 \(idx + 1)"
                let slot = slotCodes[pid] ?? "\(idx + 1)"
                let modelSlug = turn.providerSnapshot[pid]?.model ?? ""
                let bodyText = turn.errors[pid].flatMap { $0.isEmpty ? nil : "> 错误: \($0)" }
                    ?? turn.responses[pid]
                    ?? "_(无回答)_"
                let isWinner = isTurnWinner(pid: pid, turn: turn)
                let activeClass = idx == 0 ? " tab-active" : ""
                let latencyMs = options.modelLatenciesMs[pid]
                let latencyLabel = latencyMs.map { formatLatency($0) } ?? ""
                let isFastest = (fastestPID == pid && latencyMs != nil)
                let metricsHTML = renderModelMetrics(
                    responseText: turn.responses[pid] ?? "",
                    latencyMs: latencyMs,
                    isFastest: isFastest,
                    usage: turn.tokenUsage?[pid]
                )

                html += """
                  <article class="model-card\(activeClass)" id="turn-\(turnIndex)-model-\(idx)" data-turn="\(turnIndex)" data-model-index="\(idx)" data-slot="\(MiniMarkdown.escapeAttribute(slot))" data-winner="\(isWinner ? "true" : "false")" data-latency="\(MiniMarkdown.escapeAttribute(latencyLabel))">
                    <div class="model-card-head">
                      <div class="model-identity">
                        <h3 class="model-title">
                          <span class="slot-badge">\(MiniMarkdown.escape(slot))</span>
                          <span class="model-name" data-real="\(MiniMarkdown.escapeAttribute(realName))" data-alias="\(MiniMarkdown.escapeAttribute(alias))">\(MiniMarkdown.escape(options.startInBlindMode ? alias : realName))</span>
                          \(isWinner ? "<span class=\"winner-badge reveal-only\">🏆 裁判胜出</span>" : "")
                        </h3>
                        <div class="model-meta-line reveal-only">
                          \(modelSlug.isEmpty ? "" : "<span class=\"model-sub\">\(MiniMarkdown.escape(modelSlug))</span>")
                          \(metricsHTML)
                        </div>
                      </div>
                      <button type="button" class="vote-btn" data-vote-turn="\(turnIndex)" data-vote-alias="\(MiniMarkdown.escapeAttribute(alias))" data-vote-real="\(MiniMarkdown.escapeAttribute(realName))" data-vote-slot="\(MiniMarkdown.escapeAttribute(slot))" data-vote-latency="\(MiniMarkdown.escapeAttribute(latencyLabel))">
                        👍 投它一票
                      </button>
                    </div>
                    <div class="model-content">\(MiniMarkdown.toHTML(bodyText))</div>
                  </article>
                """
            }
            html += "</div>\n"
        }

        // Debate rounds timeline
        if mode == .debate, let rounds = turn.debateRounds, !rounds.isEmpty {
            html += renderDebateRounds(rounds: rounds, turn: turn, aliases: aliases, startBlind: options.startInBlindMode)
        }

        // Tournament elimination bracket
        if options.includeBracket, let tRounds = turn.tournamentRounds, !tRounds.isEmpty {
            html += renderTournamentBracket(rounds: tRounds, turn: turn, aliases: aliases, startBlind: options.startInBlindMode)
        }

        // 4D Score bars (Council votes or Compare verdict scores)
        if options.includeScores {
            if let votes = turn.councilVotes, !votes.scores.isEmpty {
                html += renderScoreBars(
                    title: "四维评分榜（议会投票）",
                    scores: votes.scores,
                    rationale: votes.rationale,
                    turn: turn,
                    aliases: aliases,
                    startBlind: options.startInBlindMode
                )
            } else if let verdict = turn.compareVerdict, let scores = verdict.scores, !scores.isEmpty {
                html += renderScoreBars(
                    title: "四维评分榜（裁判评审）",
                    scores: scores,
                    rationale: verdict.rationale,
                    turn: turn,
                    aliases: aliases,
                    startBlind: options.startInBlindMode
                )
            }
        }

        // Verdict / Chair / Summary (masked behind reveal-only while in blind mode)
        if let verdict = turn.compareVerdict {
            let winnerReal = modelDisplayName(verdict.winnerProviderID, in: turn)
            let winnerAlias = aliases[verdict.winnerProviderID] ?? "某候选模型"
            html += """
            <div class="verdict-card reveal-only">
              <div class="section-tag">⚖️ 裁判判定</div>
              <p><strong>胜者：</strong><span class="model-name" data-real="\(MiniMarkdown.escape(winnerReal))" data-alias="\(MiniMarkdown.escape(winnerAlias))">\(MiniMarkdown.escape(winnerReal))</span></p>
              <div class="verdict-body">\(MiniMarkdown.toHTML(verdict.rationale))</div>
            </div>
            """
        }

        if let chair = turn.chairSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !chair.isEmpty {
            let chairLabel = turn.chairProviderID.map { "🪑 主席综合 · \(modelDisplayName($0, in: turn))" } ?? "🪑 主席综合结论"
            html += """
            <div class="synthesis-card reveal-only">
              <div class="section-tag">\(MiniMarkdown.escape(chairLabel))</div>
              <div class="synthesis-body">\(MiniMarkdown.toHTML(chair))</div>
            </div>
            """
        }

        if let summary = turn.summaryText?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            html += """
            <div class="summary-card reveal-only">
              <div class="section-tag">📝 中立汇总</div>
              <div class="summary-body">\(MiniMarkdown.toHTML(summary))</div>
            </div>
            """
        }

        if let synth = turn.synthesizedConclusion, !synth.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            html += """
            <div class="synthesis-card reveal-only">
              <div class="section-tag">✨ 合成最优终稿</div>
              <div class="synthesis-body">\(MiniMarkdown.toHTML(synth.text))</div>
            </div>
            """
        }

        html += "</section>\n"
        return html
    }

    private static func renderDebateRounds(
        rounds: [DebateRound],
        turn: Turn,
        aliases: [String: String],
        startBlind: Bool
    ) -> String {
        var html = "<div class=\"debate-timeline\"><h4 class=\"sub-heading\">🗣️ 多轮辩论实录</h4>\n"
        for round in rounds.sorted(by: { $0.index < $1.index }) {
            let roundTitle = round.title.trimmingCharacters(in: .whitespacesAndNewlines)
            html += "<div class=\"debate-round\"><div class=\"round-title\">ROUND \(round.index + 1)\(roundTitle.isEmpty ? "" : " · \(MiniMarkdown.escape(roundTitle))")</div><div class=\"debate-speeches\">\n"
            let order = round.panelOrder.isEmpty ? Array(round.responses.keys).sorted() : round.panelOrder
            for pid in order {
                let real = modelDisplayName(pid, in: turn)
                let alias = aliases[pid] ?? "辩手"
                let speech = round.responses[pid] ?? round.errors[pid].map { "> 错误: \($0)" } ?? "_(无发言)_"
                html += """
                  <div class="speech-card">
                    <div class="speech-author"><span class="model-name" data-real="\(MiniMarkdown.escape(real))" data-alias="\(MiniMarkdown.escape(alias))">\(MiniMarkdown.escape(startBlind ? alias : real))</span></div>
                    <div class="speech-body">\(MiniMarkdown.toHTML(speech))</div>
                  </div>
                """
            }
            html += "</div></div>\n"
        }
        html += "</div>\n"
        return html
    }

    private static func renderScoreBars(
        title: String,
        scores: [String: CouncilVote.Score],
        rationale: String,
        turn: Turn,
        aliases: [String: String],
        startBlind: Bool
    ) -> String {
        let ranked = scores.sorted { $0.value.total > $1.value.total }
        var html = """
        <div class="scoreboard">
          <h4 class="sub-heading">📊 \(MiniMarkdown.escape(title))</h4>
          <div class="score-grid">
        """
        for (rank, entry) in ranked.enumerated() {
            let real = modelDisplayName(entry.key, in: turn)
            let alias = aliases[entry.key] ?? "模型 \(rank + 1)"
            let s = entry.value
            html += """
            <div class="score-card">
              <div class="score-card-head">
                <span class="rank-pill">#\(rank + 1)</span>
                <strong class="model-name" data-real="\(MiniMarkdown.escape(real))" data-alias="\(MiniMarkdown.escape(alias))">\(MiniMarkdown.escape(startBlind ? alias : real))</strong>
                <span class="score-total">\(s.total) / 40</span>
              </div>
              \(scoreBarRow(label: "准确性", value: s.accuracy))
              \(scoreBarRow(label: "完整性", value: s.completeness))
              \(scoreBarRow(label: "可执行性", value: s.actionability))
              \(scoreBarRow(label: "清晰度", value: s.clarity))
            </div>
            """
        }
        html += "</div>\n"
        let trimmedRationale = rationale.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedRationale.isEmpty {
            html += "<blockquote class=\"score-rationale reveal-only\">\(MiniMarkdown.inline(trimmedRationale))</blockquote>\n"
        }
        html += "</div>\n"
        return html
    }

    private static func scoreBarRow(label: String, value: Int) -> String {
        let clamped = max(0, min(10, value))
        let pct = clamped * 10
        return """
        <div class="bar-row">
          <span class="bar-label">\(MiniMarkdown.escape(label))</span>
          <div class="bar-track"><div class="bar-fill" style="width: \(pct)%"></div></div>
          <span class="bar-val">\(clamped)</span>
        </div>
        """
    }

    private static func renderTournamentBracket(
        rounds: [TournamentRound],
        turn: Turn,
        aliases: [String: String],
        startBlind: Bool
    ) -> String {
        let sorted = rounds.sorted { $0.index < $1.index }
        var html = "<div class=\"bracket-wrap\"><h4 class=\"sub-heading\">🏆 淘汰赛对阵图</h4><div class=\"bracket-columns\">\n"

        for round in sorted {
            let rTitle = round.title.trimmingCharacters(in: .whitespacesAndNewlines)
            html += "<div class=\"bracket-col\"><div class=\"bracket-col-title\">ROUND \(round.index)\(rTitle.isEmpty ? "" : " · \(MiniMarkdown.escape(rTitle))")</div>\n"
            for match in round.matches {
                let aReal = modelDisplayName(match.aProviderID, in: turn)
                let aAlias = aliases[match.aProviderID] ?? "选手 A"
                let bReal = match.bProviderID.map { modelDisplayName($0, in: turn) } ?? "轮空 (BYE)"
                let bAlias = match.bProviderID.flatMap { aliases[$0] } ?? "轮空 (BYE)"
                let aWon = match.winnerProviderID == match.aProviderID
                let bWon = match.bProviderID != nil && match.winnerProviderID == match.bProviderID

                html += """
                <div class="match-card">
                  <div class="match-slot\(aWon ? " won" : "")">
                    <span class="model-name" data-real="\(MiniMarkdown.escape(aReal))" data-alias="\(MiniMarkdown.escape(aAlias))">\(MiniMarkdown.escape(startBlind ? aAlias : aReal))</span>
                    \(aWon ? "<span class=\"slot-tag\">胜</span>" : "")
                  </div>
                  <div class="match-slot\(bWon ? " won" : "")">
                    <span class="model-name" data-real="\(MiniMarkdown.escape(bReal))" data-alias="\(MiniMarkdown.escape(bAlias))">\(MiniMarkdown.escape(startBlind ? bAlias : bReal))</span>
                    \(bWon ? "<span class=\"slot-tag\">胜</span>" : "")
                  </div>
                  \(match.rationale.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "<div class=\"match-note reveal-only\">\(MiniMarkdown.inline(match.rationale))</div>")
                </div>
                """
            }
            html += "</div>\n"
        }

        if let champID = sorted.last?.matches.last?.winnerProviderID {
            let champReal = modelDisplayName(champID, in: turn)
            let champAlias = aliases[champID] ?? "冠军"
            html += """
            <div class="bracket-col champion-col">
              <div class="bracket-col-title">👑 最终冠军</div>
              <div class="champion-card">
                <div class="champion-trophy">🏆</div>
                <div class="champion-name model-name" data-real="\(MiniMarkdown.escape(champReal))" data-alias="\(MiniMarkdown.escape(champAlias))">\(MiniMarkdown.escape(startBlind ? champAlias : champReal))</div>
              </div>
            </div>
            """
        }

        html += "</div></div>\n"
        return html
    }

    // MARK: - Glance Summary & Metrics Rendering

    private static func resolveGlanceSummary(
        for turn: Turn,
        ids: [String],
        options: InteractiveBattleExportOptions
    ) -> GlanceVerdictSummary? {
        if var external = options.glanceSummariesByTurnID[turn.id], !external.cards.isEmpty {
            if options.sanitization.enabled {
                external.consensusHeadline = ExportSanitizer.sanitize(external.consensusHeadline, options: options.sanitization).text
                if let div = external.divergenceSubtitle {
                    external.divergenceSubtitle = ExportSanitizer.sanitize(div, options: options.sanitization).text
                }
                external.cards = external.cards.map { card in
                    var c = card
                    c.heroVerdict = ExportSanitizer.sanitize(c.heroVerdict, options: options.sanitization).text
                    c.oneLineReason = ExportSanitizer.sanitize(c.oneLineReason, options: options.sanitization).text
                    return c
                }
            }
            return external
        }

        let entries: [GlanceResponseEntry] = ids.enumerated().compactMap { idx, pid in
            let text = (turn.responses[pid] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            let real = modelDisplayName(pid, in: turn)
            let modelName = turn.providerSnapshot[pid]?.model ?? ""
            let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
            let slot = idx < letters.count ? String(letters[idx]) : "\(idx + 1)"
            return GlanceResponseEntry(
                id: UUID(uuidString: pid) ?? UUID(),
                providerName: real,
                modelName: modelName,
                responseText: text,
                slotCode: slot
            )
        }
        guard entries.count >= 2 else { return nil }
        return GlanceVerdictExtractor.extractInstant(
            turnID: turn.id,
            prompt: turn.prompt,
            entries: entries,
            anonymizeLabels: true
        )
    }

    private static func renderGlanceSummary(
        glance: GlanceVerdictSummary,
        turn: Turn,
        ids: [String],
        aliases: [String: String],
        startBlind: Bool
    ) -> String {
        let count = glance.cards.count
        let gridClass = (count >= 2 && count <= 4) ? " glance-grid-\(count)" : ""
        let divergenceHTML: String
        if let div = glance.divergenceSubtitle?.trimmingCharacters(in: .whitespacesAndNewlines), !div.isEmpty {
            divergenceHTML = "<span class=\"glance-divergence\">⚡ \(MiniMarkdown.escape(div))</span>"
        } else {
            divergenceHTML = ""
        }

        var html = """
        <div class="glance-board" data-glance-count="\(count)">
          <div class="glance-head">
            <span class="glance-tag">⚡ 一眼看结论 · 匿名速览</span>
            <strong class="glance-headline">\(MiniMarkdown.escape(glance.consensusHeadline))</strong>
            \(divergenceHTML)
          </div>
          <div class="glance-grid\(gridClass)">
        """

        for (idx, card) in glance.cards.enumerated() {
            let pid = idx < ids.count ? ids[idx] : nil
            let realName = pid.map { modelDisplayName($0, in: turn) } ?? (card.providerName.isEmpty ? card.displayLabel : card.providerName)
            let alias = pid.flatMap { aliases[$0] } ?? "模型 \(card.slotCode)"
            let dissentClass = card.isMinorityDissent ? " minority" : ""
            html += """
            <div class="glance-card\(dissentClass)" data-slot="\(MiniMarkdown.escapeAttribute(card.slotCode))">
              <div class="glance-card-top">
                <span class="model-name" data-real="\(MiniMarkdown.escapeAttribute(realName))" data-alias="\(MiniMarkdown.escapeAttribute(alias))">\(MiniMarkdown.escape(startBlind ? alias : realName))</span>
                \(card.isMinorityDissent ? "<span class=\"dissent-pill\">少数派</span>" : "")
              </div>
              <div class="glance-verdict">\(MiniMarkdown.escape(card.heroVerdict))</div>
              <div class="glance-reason">\(MiniMarkdown.escape(card.oneLineReason))</div>
            </div>
            """
        }

        html += """
          </div>
        </div>
        """
        return html
    }

    private static func renderModelMetrics(
        responseText: String,
        latencyMs: Int?,
        isFastest: Bool,
        usage: TurnTokenUsage?
    ) -> String {
        var chips: [String] = []
        if let ms = latencyMs, ms > 0 {
            let fastTag = isFastest ? " · 最快" : ""
            chips.append("<span class=\"metric-pill\(isFastest ? " metric-fast" : "")\">⏱️ \(MiniMarkdown.escape(formatLatency(ms)))\(fastTag)</span>")
        }
        if let usage, (usage.output > 0 || usage.input > 0) {
            let outCount = usage.output > 0 ? usage.output : usage.input
            chips.append("<span class=\"metric-pill\">🔢 \(outCount) tok</span>")
        }
        let trimmedLen = responseText.trimmingCharacters(in: .whitespacesAndNewlines).count
        if trimmedLen > 0 {
            chips.append("<span class=\"metric-pill\">📝 \(trimmedLen) 字</span>")
        }
        return chips.joined(separator: "")
    }

    static func formatLatency(_ ms: Int) -> String {
        if ms < 1000 {
            return "\(ms)ms"
        }
        let sec = Double(ms) / 1000.0
        return String(format: "%.2fs", sec)
    }

    private static func renderScorecardPanelHTML(modelCount: Int) -> String {
        let lineupHint = modelCount >= 2 ? "\(modelCount) 模型盲测" : "AI 盲测"
        return """
        <section class="scorecard-panel" id="scorecard-panel" aria-label="我的盲测评审战绩卡">
          <div class="scorecard-head">
            <div>
              <span class="scorecard-tag">🎨 战绩海报 · 100% 离线 Canvas 绘制</span>
              <h2 class="scorecard-title">我的盲测评审战绩卡</h2>
              <p class="scorecard-desc">在上方完成\(MiniMarkdown.escape(lineupHint))投票后，无需后端即可一键生成高颜值 PNG 战绩分享图，直接下载或调用系统分享发朋友圈 / 小红书 / X。</p>
            </div>
            <div class="scorecard-actions">
              <button type="button" id="generate-scorecard-btn" class="btn btn-primary" data-action="generate-scorecard">🎨 生成我的评审战绩海报</button>
              <button type="button" id="download-scorecard-btn" class="btn" data-action="download-scorecard" disabled>⬇️ 下载 PNG 战绩卡</button>
              <button type="button" id="share-scorecard-btn" class="btn" data-action="share-scorecard" disabled>📤 一键分享战绩图</button>
            </div>
          </div>
          <p id="scorecard-status" class="scorecard-status">先在上方投出你的一票，再点击「生成我的评审战绩海报」绘制专属战绩图。</p>
          <div class="scorecard-stage">
            <canvas id="scorecard-canvas" width="1080" height="1440" hidden></canvas>
            <img id="scorecard-preview" class="scorecard-preview" alt="我的盲测评审战绩卡 PNG 预览" hidden>
          </div>
        </section>
        """
    }

    private struct ScorecardPayload: Encodable, Sendable {
        struct ModelItem: Encodable, Sendable {
            let slot: String
            let alias: String
            let real: String
            let slug: String
            let latency: String
            let heroVerdict: String
            let oneLineReason: String
            let excerpt: String
            let isWinner: Bool
        }
        struct TurnItem: Encodable, Sendable {
            let index: Int
            let prompt: String
            let glanceHeadline: String
            let judgeWinnerReal: String
            let models: [ModelItem]
        }

        let title: String
        let mode: String
        let modelCount: Int
        let turns: [TurnItem]
    }

    private static func encodeBattleScorecardJSON(
        title: String,
        conversation: Conversation,
        modelCount: Int,
        options: InteractiveBattleExportOptions
    ) -> String {
        var turnItems: [ScorecardPayload.TurnItem] = []
        turnItems.reserveCapacity(conversation.turns.count)

        for (turnIndex, turn) in conversation.turns.enumerated() {
            let ids = orderedIDs(turn)
            let aliases = aliasMap(for: ids)
            let slots = slotCodeMap(for: ids)
            let glance = ids.count >= 2 ? resolveGlanceSummary(for: turn, ids: ids, options: options) : nil
            let winnerPID = resolvedTurnWinnerID(turn: turn)
            let winnerReal = winnerPID.map { modelDisplayName($0, in: turn) } ?? ""

            var models: [ScorecardPayload.ModelItem] = []
            for (idx, pid) in ids.enumerated() {
                let real = modelDisplayName(pid, in: turn)
                let alias = aliases[pid] ?? "模型 \(idx + 1)"
                let slot = slots[pid] ?? "\(idx + 1)"
                let slug = turn.providerSnapshot[pid]?.model ?? ""
                let latency = options.modelLatenciesMs[pid].map { formatLatency($0) } ?? ""
                let glanceCard = (glance != nil && idx < glance!.cards.count) ? glance!.cards[idx] : nil
                let rawBody = turn.responses[pid] ?? ""
                let plainBody = GlanceVerdictExtractor.stripMarkdown(rawBody)
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let excerpt = plainBody.count > 120 ? String(plainBody.prefix(119)) + "…" : plainBody

                models.append(
                    ScorecardPayload.ModelItem(
                        slot: slot,
                        alias: alias,
                        real: real,
                        slug: slug,
                        latency: latency,
                        heroVerdict: glanceCard?.heroVerdict ?? "",
                        oneLineReason: glanceCard?.oneLineReason ?? "",
                        excerpt: excerpt,
                        isWinner: isTurnWinner(pid: pid, turn: turn)
                    )
                )
            }

            let plainPrompt = GlanceVerdictExtractor.stripMarkdown(turn.prompt)
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let clampedPrompt = plainPrompt.count > 140 ? String(plainPrompt.prefix(139)) + "…" : plainPrompt

            turnItems.append(
                ScorecardPayload.TurnItem(
                    index: turnIndex,
                    prompt: clampedPrompt,
                    glanceHeadline: glance?.consensusHeadline ?? "",
                    judgeWinnerReal: winnerReal,
                    models: models
                )
            )
        }

        let payload = ScorecardPayload(
            title: title,
            mode: conversation.mode.localizedDisplayName,
            modelCount: modelCount,
            turns: turnItems
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(payload),
              let rawJSON = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return MiniMarkdown.escapeForInlineScript(rawJSON)
    }

    // MARK: - Helpers

    private static func orderedIDs(_ turn: Turn) -> [String] {
        if !turn.panelOrder.isEmpty { return turn.panelOrder }
        return Array(turn.responses.keys).sorted()
    }

    private static func slotCodeMap(for ids: [String]) -> [String: String] {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        var map: [String: String] = [:]
        for (idx, pid) in ids.enumerated() {
            map[pid] = idx < letters.count ? String(letters[idx]) : "\(idx + 1)"
        }
        return map
    }

    private static func aliasMap(for ids: [String]) -> [String: String] {
        let codes = slotCodeMap(for: ids)
        var map: [String: String] = [:]
        for pid in ids {
            map[pid] = "模型 \(codes[pid] ?? "?")"
        }
        return map
    }

    private static func fastestProviderID(in ids: [String], latencies: [String: Int]) -> String? {
        var best: (id: String, ms: Int)?
        for pid in ids {
            guard let ms = latencies[pid], ms > 0 else { continue }
            if best == nil || ms < best!.ms {
                best = (pid, ms)
            }
        }
        return best?.id
    }

    private static func resolvedTurnWinnerID(turn: Turn) -> String? {
        if let winner = turn.compareVerdict?.winnerProviderID { return winner }
        if let champ = turn.tournamentRounds?.sorted(by: { $0.index < $1.index }).last?.matches.last?.winnerProviderID {
            return champ
        }
        if let votes = turn.councilVotes,
           let top = votes.scores.max(by: { $0.value.total < $1.value.total }) {
            return top.key
        }
        return nil
    }

    private static func modelDisplayName(_ pid: String, in turn: Turn) -> String {
        if let cfg = turn.providerSnapshot[pid], !cfg.displayName.isEmpty {
            return cfg.displayName
        }
        return String(pid.prefix(8))
    }

    private static func isTurnWinner(pid: String, turn: Turn) -> Bool {
        if turn.compareVerdict?.winnerProviderID == pid { return true }
        if let champ = turn.tournamentRounds?.sorted(by: { $0.index < $1.index }).last?.matches.last?.winnerProviderID,
           champ == pid {
            return true
        }
        if let votes = turn.councilVotes,
           let top = votes.scores.max(by: { $0.value.total < $1.value.total }),
           top.key == pid {
            return true
        }
        return false
    }

    // MARK: - Embedded CSS & JS (Zero CDN / Offline Ready)

    private static let css = """
    :root {
      color-scheme: light dark;
      --bg: #f4f6fb;
      --surface: #ffffff;
      --surface-soft: #f8fafc;
      --text: #16181d;
      --muted: #5d6472;
      --border: rgba(15, 23, 42, 0.10);
      --accent: #2563eb;
      --accent-soft: rgba(37, 99, 235, 0.12);
      --win: #0f9d58;
      --win-soft: rgba(15, 157, 88, 0.14);
      --shadow: 0 12px 32px rgba(15, 23, 42, 0.08);
    }
    @media (prefers-color-scheme: dark) {
      :root {
        --bg: #0f1117;
        --surface: #171a23;
        --surface-soft: #1e2330;
        --text: #f1f5f9;
        --muted: #94a3b8;
        --border: rgba(148, 163, 184, 0.18);
        --accent: #60a5fa;
        --accent-soft: rgba(96, 165, 250, 0.16);
        --win: #34d399;
        --win-soft: rgba(52, 211, 153, 0.16);
        --shadow: 0 14px 36px rgba(0, 0, 0, 0.35);
      }
    }
    * { box-sizing: border-box; }
    body {
      margin: 0; font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "Segoe UI", sans-serif;
      background: var(--bg); color: var(--text); line-height: 1.65;
    }
    body.blind-active .reveal-only { display: none !important; }
    .hero {
      background: linear-gradient(135deg, rgba(37,99,235,0.14), rgba(16,185,129,0.10));
      border-bottom: 1px solid var(--border); padding: 28px 20px 22px;
    }
    .hero-inner, .container { max-width: 1180px; margin: 0 auto; }
    .container { padding: 24px 20px 64px; display: flex; flex-direction: column; gap: 24px; }
    .badge-row { display: flex; flex-wrap: wrap; gap: 8px; margin-bottom: 10px; }
    .mode-badge, .lineup-badge, .meta-badge, .safeshare-badge {
      font-size: 12px; font-weight: 700; padding: 4px 10px; border-radius: 999px;
    }
    .mode-badge { background: var(--accent); color: #fff; }
    .lineup-badge { background: linear-gradient(135deg, #7c3aed, #ec4899); color: #fff; }
    .meta-badge { background: var(--surface); border: 1px solid var(--border); color: var(--muted); }
    .safeshare-badge { background: var(--win-soft); color: var(--win); }
    .confetti-canvas {
      position: fixed; inset: 0; width: 100%; height: 100%;
      pointer-events: none; z-index: 9999;
    }
    h1 { margin: 4px 0 6px; font-size: 28px; font-weight: 800; letter-spacing: -0.02em; }
    .hero-subtitle { margin: 0 0 16px; color: var(--muted); font-size: 14px; }
    .toolbar { display: flex; flex-wrap: wrap; align-items: center; gap: 10px; }
    .btn {
      border: 1px solid var(--border); background: var(--surface); color: var(--text);
      padding: 8px 14px; border-radius: 10px; font-size: 13px; font-weight: 700; cursor: pointer;
    }
    .btn-primary { background: var(--accent); color: #fff; border-color: transparent; }
    .btn-chip.active { background: var(--accent-soft); color: var(--accent); border-color: var(--accent); }
    .layout-switch { display: inline-flex; gap: 6px; }
    .vote-tally { font-size: 13px; font-weight: 600; color: var(--muted); margin-left: auto; }
    .turn-card {
      background: var(--surface); border: 1px solid var(--border); border-radius: 20px;
      padding: 20px; box-shadow: var(--shadow); display: flex; flex-direction: column; gap: 16px;
    }
    .turn-header { display: flex; align-items: center; flex-wrap: wrap; gap: 8px; }
    .turn-pill { background: var(--accent-soft); color: var(--accent); font-weight: 800; font-size: 12px; padding: 3px 10px; border-radius: 999px; }
    .turn-mode { font-size: 12px; color: var(--muted); font-weight: 600; }
    .roster-pill { font-size: 11px; font-weight: 700; color: #7c3aed; background: rgba(124, 58, 237, 0.12); padding: 2px 9px; border-radius: 999px; }
    .prompt-box { background: var(--surface-soft); border: 1px solid var(--border); border-radius: 14px; padding: 14px 16px; }
    .prompt-label { font-size: 11px; font-weight: 800; text-transform: uppercase; letter-spacing: 0.06em; color: var(--muted); margin-bottom: 4px; }
    .glance-board {
      background: linear-gradient(135deg, rgba(37,99,235,0.06), rgba(124,58,237,0.06));
      border: 1px solid var(--border); border-radius: 16px; padding: 14px 16px;
      display: flex; flex-direction: column; gap: 12px;
    }
    .glance-head { display: flex; flex-wrap: wrap; align-items: center; gap: 8px; }
    .glance-tag {
      font-size: 11px; font-weight: 800; padding: 3px 9px; border-radius: 999px;
      background: var(--accent-soft); color: var(--accent);
    }
    .glance-headline { font-size: 16px; font-weight: 800; letter-spacing: -0.01em; }
    .glance-divergence {
      font-size: 12px; font-weight: 700; padding: 2px 9px; border-radius: 999px;
      background: rgba(245, 158, 11, 0.15); color: #b45309;
    }
    @media (prefers-color-scheme: dark) {
      .glance-divergence { color: #fbbf24; }
    }
    .glance-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(210px, 1fr)); gap: 10px; }
    .glance-grid-2 { grid-template-columns: repeat(2, minmax(0, 1fr)); }
    .glance-grid-3 { grid-template-columns: repeat(3, minmax(0, 1fr)); }
    .glance-grid-4 { grid-template-columns: repeat(2, minmax(0, 1fr)); }
    .glance-card {
      background: var(--surface); border: 1px solid var(--border); border-radius: 13px;
      padding: 12px 14px; display: flex; flex-direction: column; gap: 4px;
      transition: transform 0.45s cubic-bezier(0.22, 1, 0.36, 1), border-color 0.25s ease;
    }
    .glance-card.minority {
      background: rgba(254, 243, 199, 0.65); border-color: rgba(245, 158, 11, 0.45);
    }
    @media (prefers-color-scheme: dark) {
      .glance-card.minority { background: rgba(245, 158, 11, 0.14); border-color: rgba(251, 191, 36, 0.35); }
    }
    .glance-card-top { display: flex; align-items: center; justify-content: space-between; gap: 6px; font-size: 12px; font-weight: 800; color: var(--muted); }
    .dissent-pill { font-size: 10px; font-weight: 800; padding: 1px 7px; border-radius: 999px; background: rgba(245, 158, 11, 0.2); color: #b45309; }
    @media (prefers-color-scheme: dark) { .dissent-pill { color: #fbbf24; } }
    .glance-verdict { font-size: 20px; font-weight: 900; letter-spacing: -0.02em; line-height: 1.25; }
    .glance-reason { font-size: 12px; color: var(--muted); line-height: 1.45; }
    .reveal-banner {
      background: linear-gradient(135deg, var(--win-soft), var(--accent-soft));
      border: 1px solid var(--win); color: var(--text);
      border-radius: 14px; padding: 12px 16px; font-size: 14px; font-weight: 700;
      animation: bannerPop 0.35s ease;
    }
    @keyframes bannerPop {
      from { opacity: 0; transform: translateY(-6px) scale(0.98); }
      to { opacity: 1; transform: translateY(0) scale(1); }
    }
    @keyframes cardFlipReveal {
      0% { transform: perspective(900px) rotateY(0deg) scale(1); }
      45% { transform: perspective(900px) rotateY(14deg) scale(0.985); }
      100% { transform: perspective(900px) rotateY(0deg) scale(1); }
    }
    .flip-revealing { animation: cardFlipReveal 0.55s cubic-bezier(0.22, 1, 0.36, 1); }
    @media (prefers-reduced-motion: reduce) {
      .flip-revealing, .reveal-banner { animation: none !important; }
    }
    .tab-strip { display: none; flex-wrap: wrap; gap: 8px; }
    body.layout-tabs .tab-strip { display: flex; }
    .tab-btn {
      border: 1px solid var(--border); background: var(--surface-soft); color: var(--text);
      padding: 7px 14px; border-radius: 999px; font-size: 13px; font-weight: 700; cursor: pointer;
    }
    .tab-btn.active { background: var(--accent); color: #fff; border-color: transparent; }
    .battle-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(300px, 1fr)); gap: 14px; }
    .battle-grid-2 { grid-template-columns: repeat(2, minmax(0, 1fr)); }
    .battle-grid-3 { grid-template-columns: repeat(3, minmax(0, 1fr)); }
    .battle-grid-4 { grid-template-columns: repeat(2, minmax(0, 1fr)); }
    @media (max-width: 760px) {
      .battle-grid-2, .battle-grid-3, .battle-grid-4,
      .glance-grid-2, .glance-grid-3, .glance-grid-4 {
        grid-template-columns: 1fr;
      }
    }
    body.layout-tabs .battle-grid { display: block; }
    body.layout-tabs .model-card { display: none; }
    body.layout-tabs .model-card.tab-active { display: block; }
    .model-card {
      background: var(--surface-soft); border: 1px solid var(--border); border-radius: 16px;
      padding: 16px; display: flex; flex-direction: column; gap: 10px;
      transition: border-color 0.25s ease, box-shadow 0.25s ease, transform 0.35s ease;
    }
    .model-card.voted { border-color: var(--accent); box-shadow: 0 0 0 2px var(--accent-soft); }
    .model-card-head { display: flex; justify-content: space-between; align-items: flex-start; gap: 10px; }
    .model-identity { display: flex; flex-direction: column; gap: 4px; min-width: 0; }
    .model-title { margin: 0; font-size: 16px; display: flex; flex-wrap: wrap; align-items: center; gap: 6px; }
    .slot-badge {
      display: inline-flex; align-items: center; justify-content: center;
      width: 22px; height: 22px; border-radius: 7px; font-size: 12px; font-weight: 800;
      background: var(--accent-soft); color: var(--accent); flex-shrink: 0;
    }
    .model-meta-line { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; }
    .model-sub { font-size: 12px; color: var(--muted); font-family: ui-monospace, SFMono-Regular, Menlo, monospace; }
    .metric-pill {
      font-size: 11px; font-weight: 700; color: var(--muted);
      background: var(--surface); border: 1px solid var(--border);
      padding: 1px 7px; border-radius: 999px;
    }
    .metric-fast { color: var(--win); background: var(--win-soft); border-color: transparent; }
    .winner-badge { font-size: 11px; background: var(--win-soft); color: var(--win); padding: 2px 8px; border-radius: 999px; }
    .vote-btn {
      border: 1px solid var(--border); background: var(--surface); color: var(--text);
      padding: 6px 11px; border-radius: 999px; font-size: 12px; font-weight: 700; cursor: pointer; white-space: nowrap;
    }
    .vote-btn.voted { background: var(--accent); color: #fff; border-color: transparent; }
    .model-content pre { background: #141720; color: #e2e8f0; padding: 12px; border-radius: 10px; overflow-x: auto; font-size: 13px; }
    .model-content code { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 0.88em; }
    .model-content table { border-collapse: collapse; width: 100%; margin: 8px 0; font-size: 13px; }
    .model-content th, .model-content td { border: 1px solid var(--border); padding: 6px 8px; text-align: left; }
    .sub-heading { margin: 4px 0 10px; font-size: 15px; font-weight: 800; }
    .score-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(240px, 1fr)); gap: 12px; }
    .score-card { background: var(--surface-soft); border: 1px solid var(--border); border-radius: 14px; padding: 14px; }
    .score-card-head { display: flex; align-items: center; gap: 8px; margin-bottom: 10px; }
    .rank-pill { background: var(--accent-soft); color: var(--accent); font-size: 11px; font-weight: 800; padding: 2px 7px; border-radius: 999px; }
    .score-total { margin-left: auto; font-size: 12px; font-weight: 800; color: var(--win); }
    .bar-row { display: grid; grid-template-columns: 56px 1fr 24px; align-items: center; gap: 8px; margin: 6px 0; font-size: 12px; }
    .bar-track { height: 8px; background: var(--border); border-radius: 999px; overflow: hidden; }
    .bar-fill { height: 100%; background: linear-gradient(90deg, var(--accent), var(--win)); border-radius: 999px; }
    .bar-val { text-align: right; font-weight: 700; color: var(--muted); }
    .bracket-columns { display: flex; flex-wrap: nowrap; overflow-x: auto; gap: 16px; padding-bottom: 6px; }
    .bracket-col { min-width: 230px; display: flex; flex-direction: column; gap: 10px; }
    .bracket-col-title { font-size: 12px; font-weight: 800; color: var(--muted); }
    .match-card { background: var(--surface-soft); border: 1px solid var(--border); border-radius: 12px; padding: 10px; display: flex; flex-direction: column; gap: 6px; }
    .match-slot { display: flex; justify-content: space-between; align-items: center; padding: 6px 8px; border-radius: 8px; background: var(--surface); font-size: 13px; }
    .match-slot.won { background: var(--win-soft); color: var(--win); font-weight: 800; }
    .slot-tag { font-size: 11px; font-weight: 800; }
    .match-note { font-size: 12px; color: var(--muted); border-top: 1px dashed var(--border); padding-top: 6px; }
    .champion-card { background: linear-gradient(135deg, var(--win-soft), var(--accent-soft)); border: 1px solid var(--win); border-radius: 16px; padding: 18px; text-align: center; }
    .champion-trophy { font-size: 28px; }
    .champion-name { font-size: 16px; font-weight: 800; margin-top: 6px; }
    .debate-round { border-left: 3px solid var(--accent); padding-left: 12px; margin-bottom: 12px; }
    .round-title { font-size: 12px; font-weight: 800; color: var(--accent); margin-bottom: 8px; }
    .debate-speeches { display: grid; grid-template-columns: repeat(auto-fit, minmax(260px, 1fr)); gap: 10px; }
    .speech-card { background: var(--surface-soft); border: 1px solid var(--border); border-radius: 12px; padding: 12px; }
    .speech-author { font-size: 12px; font-weight: 800; margin-bottom: 6px; }
    .verdict-card, .synthesis-card, .summary-card {
      background: var(--surface-soft); border: 1px solid var(--border); border-radius: 14px; padding: 14px 16px;
    }
    .section-tag { font-size: 12px; font-weight: 800; color: var(--accent); margin-bottom: 6px; }
    .scorecard-panel {
      background: var(--surface); border: 1px solid var(--border); border-radius: 20px;
      padding: 20px; box-shadow: var(--shadow); display: flex; flex-direction: column; gap: 14px;
    }
    .scorecard-head { display: flex; flex-wrap: wrap; justify-content: space-between; align-items: flex-start; gap: 14px; }
    .scorecard-tag {
      display: inline-block; font-size: 11px; font-weight: 800; padding: 3px 10px; border-radius: 999px;
      background: linear-gradient(135deg, rgba(37,99,235,0.14), rgba(124,58,237,0.16)); color: var(--accent);
      margin-bottom: 6px;
    }
    .scorecard-title { margin: 0 0 4px; font-size: 20px; font-weight: 800; }
    .scorecard-desc { margin: 0; font-size: 13px; color: var(--muted); max-width: 600px; }
    .scorecard-actions { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; }
    .scorecard-actions .btn:disabled { opacity: 0.48; cursor: not-allowed; }
    .scorecard-status { margin: 0; font-size: 13px; font-weight: 600; color: var(--muted); }
    .scorecard-stage { display: flex; justify-content: center; }
    .scorecard-preview {
      max-width: min(420px, 100%); height: auto; border-radius: 18px;
      border: 1px solid var(--border); box-shadow: 0 18px 42px rgba(15, 23, 42, 0.22);
    }
    .footer { text-align: center; color: var(--muted); font-size: 12px; padding: 24px 16px 40px; border-top: 1px solid var(--border); }
    """

    private static let javascript = """
    (function() {
      let blindMode = document.body.classList.contains('blind-active');
      const autoRevealOnVote = document.body.dataset.autoReveal !== 'false';
      const votes = {};

      function triggerFlipAnimation() {
        document.querySelectorAll('.model-card, .glance-card').forEach(el => {
          el.classList.remove('flip-revealing');
          void el.offsetWidth;
          el.classList.add('flip-revealing');
        });
      }

      function launchConfetti() {
        if (window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches) return;
        const canvas = document.getElementById('kown-confetti-canvas');
        if (!canvas || !canvas.getContext) return;
        const ctx = canvas.getContext('2d');
        const dpr = Math.min(window.devicePixelRatio || 1, 2);
        const width = window.innerWidth;
        const height = window.innerHeight;
        canvas.width = Math.floor(width * dpr);
        canvas.height = Math.floor(height * dpr);
        ctx.setTransform(dpr, 0, 0, dpr, 0, 0);

        const colors = ['#2563eb', '#7c3aed', '#ec4899', '#10b981', '#f59e0b', '#06b6d4'];
        const particles = [];
        for (let i = 0; i < 84; i++) {
          const angle = (Math.random() * Math.PI) - Math.PI;
          const speed = 5 + Math.random() * 9;
          particles.push({
            x: width * (0.2 + Math.random() * 0.6),
            y: height * 0.25 + (Math.random() * 40 - 20),
            vx: Math.cos(angle) * speed + (Math.random() - 0.5) * 6,
            vy: -Math.abs(Math.sin(angle) * speed) - 2,
            size: 5 + Math.random() * 6,
            color: colors[i % colors.length],
            rot: Math.random() * Math.PI * 2,
            vrot: (Math.random() - 0.5) * 0.25,
            life: 1
          });
        }

        let frame = 0;
        function step() {
          frame++;
          ctx.clearRect(0, 0, width, height);
          let alive = false;
          for (const p of particles) {
            if (p.life <= 0) continue;
            p.x += p.vx;
            p.y += p.vy;
            p.vy += 0.28;
            p.vx *= 0.99;
            p.rot += p.vrot;
            p.life -= 0.014;
            if (p.life > 0 && p.y < height + 30) {
              alive = true;
              ctx.save();
              ctx.globalAlpha = Math.max(0, p.life);
              ctx.translate(p.x, p.y);
              ctx.rotate(p.rot);
              ctx.fillStyle = p.color;
              ctx.fillRect(-p.size / 2, -p.size * 0.3, p.size, p.size * 0.6);
              ctx.restore();
            }
          }
          if (alive && frame < 110) {
            requestAnimationFrame(step);
          } else {
            ctx.clearRect(0, 0, width, height);
          }
        }
        requestAnimationFrame(step);
      }

      function updateRevealBanners() {
        document.querySelectorAll('.turn-card').forEach(section => {
          const turnIdx = section.dataset.turnIndex;
          const banner = section.querySelector('[data-reveal-banner]');
          if (!banner) return;
          const v = votes[turnIdx];
          if (!v || blindMode) {
            banner.hidden = true;
            banner.textContent = '';
            return;
          }
          const judgeWinner = section.dataset.judgeWinnerReal || '';
          const latencyNote = v.latency ? (' · 耗时 ' + v.latency) : '';
          let msg = '🎉 身份已揭晓！你盲选的「' + v.alias + '」真身是 ' + v.real + latencyNote;
          if (judgeWinner) {
            msg += (judgeWinner === v.real)
              ? ' · 🎯 与裁判判定英雄所见略同！'
              : (' · ⚖️ 裁判选了 ' + judgeWinner + '，你眼光很独到！');
          }
          banner.textContent = msg;
          banner.hidden = false;
        });
      }

      function updateModelLabels(animate) {
        document.querySelectorAll('.model-name').forEach(el => {
          el.textContent = blindMode ? (el.dataset.alias || el.dataset.real) : (el.dataset.real || el.dataset.alias);
        });
        const btn = document.getElementById('toggle-blind-btn');
        if (btn) {
          btn.textContent = blindMode ? '🔓 揭晓模型身份' : '🎭 切回盲测猜模型模式';
        }
        document.body.classList.toggle('blind-active', blindMode);
        document.body.classList.toggle('revealed-active', !blindMode);
        if (animate && !blindMode) {
          triggerFlipAnimation();
          launchConfetti();
        }
        updateRevealBanners();
        updateVoteSummary();
      }

      function updateVoteSummary() {
        const el = document.getElementById('vote-tally');
        if (!el) return;
        const keys = Object.keys(votes);
        if (keys.length === 0) {
          el.textContent = '尚未投票 · 选择你更满意的回答';
          return;
        }
        const summary = keys.map(k => {
          const v = votes[k];
          return '第' + (Number(k) + 1) + '轮投给 ' + (blindMode ? v.alias : v.real);
        }).join(' · ');
        el.textContent = '你的投票：' + summary;
        const scStatus = document.getElementById('scorecard-status');
        if (scStatus && !lastScorecardDataURL) {
          scStatus.textContent = '🎉 投票已记录！点击上方「🎨 生成我的评审战绩海报」即可离线绘制你的 PNG 战绩分享图。';
        }
      }

      const toggleBtn = document.getElementById('toggle-blind-btn');
      if (toggleBtn) {
        toggleBtn.addEventListener('click', () => {
          const wasBlind = blindMode;
          blindMode = !blindMode;
          updateModelLabels(wasBlind && !blindMode);
        });
      }

      document.querySelectorAll('[data-layout]').forEach(btn => {
        btn.addEventListener('click', () => {
          const layout = btn.dataset.layout;
          document.body.classList.toggle('layout-tabs', layout === 'tabs');
          document.querySelectorAll('[data-layout]').forEach(b => b.classList.toggle('active', b === btn));
        });
      });

      document.querySelectorAll('.tab-btn').forEach(btn => {
        btn.addEventListener('click', () => {
          const section = btn.closest('.turn-card');
          if (!section) return;
          section.querySelectorAll('.tab-btn').forEach(b => b.classList.toggle('active', b === btn));
          const targetId = btn.dataset.tabTarget;
          section.querySelectorAll('.model-card').forEach(card => {
            card.classList.toggle('tab-active', card.id === targetId);
          });
        });
      });

      document.querySelectorAll('.vote-btn').forEach(btn => {
        btn.addEventListener('click', () => {
          const turn = btn.dataset.voteTurn;
          const section = btn.closest('.turn-card');
          if (!section) return;
          votes[turn] = {
            alias: btn.dataset.voteAlias,
            real: btn.dataset.voteReal,
            slot: btn.dataset.voteSlot || '',
            latency: btn.dataset.voteLatency || ''
          };
          section.querySelectorAll('.vote-btn').forEach(b => {
            const isSel = b === btn;
            b.classList.toggle('voted', isSel);
            b.textContent = isSel ? '✅ 已投票' : '👍 投它一票';
          });
          section.querySelectorAll('.model-card').forEach(card => {
            card.classList.toggle('voted', card.contains(btn));
          });
          if (blindMode && autoRevealOnVote) {
            blindMode = false;
            updateModelLabels(true);
          } else {
            updateRevealBanners();
            updateVoteSummary();
          }
        });
      });

      let lastScorecardDataURL = '';

      function parseBattleData() {
        const el = document.getElementById('kown-battle-data');
        if (!el) return null;
        try { return JSON.parse(el.textContent || '{}'); } catch (_) { return null; }
      }

      function drawRoundedRect(ctx, x, y, w, h, r) {
        const radius = Math.min(r, w / 2, h / 2);
        ctx.beginPath();
        ctx.moveTo(x + radius, y);
        ctx.arcTo(x + w, y, x + w, y + h, radius);
        ctx.arcTo(x + w, y + h, x, y + h, radius);
        ctx.arcTo(x, y + h, x, y, radius);
        ctx.arcTo(x, y, x + w, y, radius);
        ctx.closePath();
      }

      function wrapCanvasLines(ctx, text, maxWidth, maxLines) {
        const chars = Array.from(String(text || '').trim());
        if (chars.length === 0) return [];
        const lines = [];
        let current = '';
        for (let i = 0; i < chars.length; i++) {
          const next = current + chars[i];
          if (ctx.measureText(next).width > maxWidth && current.length > 0) {
            lines.push(current);
            current = chars[i];
            if (lines.length >= maxLines) {
              const last = lines[maxLines - 1];
              lines[maxLines - 1] = last.slice(0, Math.max(1, last.length - 1)) + '…';
              return lines;
            }
          } else {
            current = next;
          }
        }
        if (current && lines.length < maxLines) lines.push(current);
        return lines;
      }

      function renderScorecardCanvas() {
        const statusEl = document.getElementById('scorecard-status');
        const canvas = document.getElementById('scorecard-canvas');
        const preview = document.getElementById('scorecard-preview');
        const dlBtn = document.getElementById('download-scorecard-btn');
        const shareBtn = document.getElementById('share-scorecard-btn');
        if (!canvas || !canvas.getContext) return;

        const voteKeys = Object.keys(votes);
        if (voteKeys.length === 0) {
          if (statusEl) statusEl.textContent = '请先在上方任选一个回答点击「👍 投它一票」，再生成你的盲测评审战绩海报！';
          const firstVote = document.querySelector('.vote-btn');
          if (firstVote && firstVote.scrollIntoView) {
            firstVote.scrollIntoView({ behavior: 'smooth', block: 'center' });
          }
          return;
        }

        const data = parseBattleData();
        if (!data || !Array.isArray(data.turns) || data.turns.length === 0) return;

        const chosenTurnKey = voteKeys[voteKeys.length - 1];
        const turnIdx = Number(chosenTurnKey) || 0;
        const turnData = data.turns[turnIdx] || data.turns[0];
        const vote = votes[chosenTurnKey];
        const pickedModel = (turnData.models || []).find(m => m.real === vote.real || m.alias === vote.alias)
          || { slot: vote.slot || 'A', alias: vote.alias, real: vote.real, slug: '', latency: vote.latency || '', heroVerdict: '', oneLineReason: '', excerpt: '' };

        const W = 1080, H = 1440;
        canvas.width = W;
        canvas.height = H;
        const ctx = canvas.getContext('2d');
        const fontSans = '-apple-system, BlinkMacSystemFont, "PingFang SC", "Hiragino Sans GB", "Segoe UI", sans-serif';

        // 1) Background gradient + glow orbs
        const bg = ctx.createLinearGradient(0, 0, W, H);
        bg.addColorStop(0, '#0b1120');
        bg.addColorStop(0.52, '#172554');
        bg.addColorStop(1, '#1e1b4b');
        ctx.fillStyle = bg;
        ctx.fillRect(0, 0, W, H);

        const orb1 = ctx.createRadialGradient(180, 200, 20, 180, 200, 380);
        orb1.addColorStop(0, 'rgba(59, 130, 246, 0.34)');
        orb1.addColorStop(1, 'rgba(59, 130, 246, 0)');
        ctx.fillStyle = orb1;
        ctx.fillRect(0, 0, W, H);

        const orb2 = ctx.createRadialGradient(900, 1180, 20, 900, 1180, 420);
        orb2.addColorStop(0, 'rgba(16, 185, 129, 0.28)');
        orb2.addColorStop(1, 'rgba(16, 185, 129, 0)');
        ctx.fillStyle = orb2;
        ctx.fillRect(0, 0, W, H);

        // 2) Top brand bar
        drawRoundedRect(ctx, 64, 62, 340, 52, 26);
        ctx.fillStyle = 'rgba(255, 255, 255, 0.12)';
        ctx.fill();
        ctx.fillStyle = '#93c5fd';
        ctx.font = '700 22px ' + fontSans;
        ctx.fillText('KOWN · 盲测评审战绩卡', 94, 96);

        const rosterText = (data.modelCount || (turnData.models || []).length) + ' 模型匿名盲测 · ' + (data.mode || '对比');
        ctx.font = '600 22px ' + fontSans;
        ctx.fillStyle = 'rgba(226, 232, 240, 0.85)';
        const rtWidth = ctx.measureText(rosterText).width;
        ctx.fillText(rosterText, W - 64 - rtWidth, 96);

        // 3) Battle Title
        ctx.fillStyle = '#ffffff';
        ctx.font = '800 46px ' + fontSans;
        const titleLines = wrapCanvasLines(ctx, data.title || 'Kown AI 盲测对战', W - 128, 2);
        let y = 186;
        for (const line of titleLines) {
          ctx.fillText(line, 64, y);
          y += 60;
        }

        // 4) Prompt Card
        y += 14;
        drawRoundedRect(ctx, 64, y, W - 128, 200, 28);
        ctx.fillStyle = 'rgba(255, 255, 255, 0.08)';
        ctx.fill();
        ctx.strokeStyle = 'rgba(148, 163, 184, 0.25)';
        ctx.lineWidth = 2;
        ctx.stroke();

        ctx.fillStyle = '#93c5fd';
        ctx.font = '700 22px ' + fontSans;
        ctx.fillText('🎯 盲测考题', 98, y + 48);

        ctx.fillStyle = '#f1f5f9';
        ctx.font = '600 30px ' + fontSans;
        const promptLines = wrapCanvasLines(ctx, turnData.prompt || '多模型匿名盲测', W - 196, 3);
        let py = y + 96;
        for (const line of promptLines) {
          ctx.fillText(line, 98, py);
          py += 44;
        }
        y += 232;

        // 5) My Pick Champion Spotlight Card
        const heroGrad = ctx.createLinearGradient(64, y, W - 64, y + 450);
        heroGrad.addColorStop(0, 'rgba(37, 99, 235, 0.34)');
        heroGrad.addColorStop(1, 'rgba(16, 185, 129, 0.26)');
        drawRoundedRect(ctx, 64, y, W - 128, 450, 32);
        ctx.fillStyle = heroGrad;
        ctx.fill();
        ctx.strokeStyle = 'rgba(96, 165, 250, 0.65)';
        ctx.lineWidth = 3;
        ctx.stroke();

        ctx.fillStyle = '#fde68a';
        ctx.font = '800 24px ' + fontSans;
        ctx.fillText('🏆 我盲选的冠军模型 · 匿名 ' + pickedModel.alias + ' 真身揭晓', 102, y + 58);

        ctx.fillStyle = '#ffffff';
        ctx.font = '900 62px ' + fontSans;
        const pickLines = wrapCanvasLines(ctx, pickedModel.real, W - 204, 1);
        ctx.fillText(pickLines[0] || pickedModel.real, 102, y + 146);

        // Slug + Latency + Judge Match chip
        const metaParts = [];
        if (pickedModel.slug) metaParts.push(pickedModel.slug);
        if (pickedModel.latency) metaParts.push('耗时 ' + pickedModel.latency);
        if (turnData.judgeWinnerReal) {
          metaParts.push(turnData.judgeWinnerReal === pickedModel.real ? '🎯 与裁判一致' : '💡 独到评审眼光');
        }
        ctx.fillStyle = '#bfdbfe';
        ctx.font = '600 24px ' + fontSans;
        ctx.fillText(metaParts.join('  ·  ') || '单文件离线盲测投票认证', 102, y + 196);

        // Verdict / Reason box inside Spotlight
        drawRoundedRect(ctx, 102, y + 228, W - 204, 184, 22);
        ctx.fillStyle = 'rgba(15, 23, 42, 0.48)';
        ctx.fill();
        const verdictLead = pickedModel.heroVerdict
          ? ('核心结论：' + pickedModel.heroVerdict)
          : (turnData.glanceHeadline ? ('本轮共识：' + turnData.glanceHeadline) : '入选亮点摘要');
        ctx.fillStyle = '#34d399';
        ctx.font = '800 26px ' + fontSans;
        ctx.fillText(verdictLead, 130, y + 276);

        const takeawayText = pickedModel.oneLineReason || pickedModel.excerpt || '回答结构清晰、洞察精准，赢得我的盲测一票。';
        ctx.fillStyle = '#e2e8f0';
        ctx.font = '500 26px ' + fontSans;
        const takeLines = wrapCanvasLines(ctx, takeawayText, W - 260, 3);
        let ty = y + 322;
        for (const line of takeLines) {
          ctx.fillText(line, 130, ty);
          ty += 38;
        }
        y += 486;

        // 6) Full Roster Lineup Strip (2~4 models)
        const roster = (turnData.models || []).slice(0, 4);
        if (roster.length > 0) {
          ctx.fillStyle = '#cbd5e1';
          ctx.font = '700 22px ' + fontSans;
          ctx.fillText('📋 同台盲测全阵容揭晓', 64, y + 12);
          y += 32;

          const cols = roster.length <= 2 ? roster.length : 2;
          const gap = 20;
          const cardW = (W - 128 - gap * (cols - 1)) / cols;
          const cardH = roster.length <= 2 ? 156 : 114;

          roster.forEach((m, idx) => {
            const col = idx % cols;
            const row = Math.floor(idx / cols);
            const cx = 64 + col * (cardW + gap);
            const cy = y + row * (cardH + gap);
            const isPick = m.real === pickedModel.real && m.alias === pickedModel.alias;

            drawRoundedRect(ctx, cx, cy, cardW, cardH, 20);
            ctx.fillStyle = isPick ? 'rgba(59, 130, 246, 0.24)' : 'rgba(255, 255, 255, 0.07)';
            ctx.fill();
            ctx.strokeStyle = isPick ? '#60a5fa' : 'rgba(148, 163, 184, 0.22)';
            ctx.lineWidth = isPick ? 2.5 : 1.5;
            ctx.stroke();

            ctx.fillStyle = isPick ? '#fde68a' : '#94a3b8';
            ctx.font = '700 20px ' + fontSans;
            ctx.fillText((isPick ? '★ ' : '') + m.alias + (m.latency ? ' · ' + m.latency : ''), cx + 22, cy + 38);

            ctx.fillStyle = '#ffffff';
            ctx.font = '800 26px ' + fontSans;
            const mName = wrapCanvasLines(ctx, m.real, cardW - 44, 1)[0] || m.real;
            ctx.fillText(mName, cx + 22, cy + 74);

            if (m.heroVerdict) {
              ctx.fillStyle = '#34d399';
              ctx.font = '700 20px ' + fontSans;
              ctx.fillText('结论：' + m.heroVerdict, cx + 22, cy + 102);
            }
          });
        }

        // 7) Footer Branding
        ctx.strokeStyle = 'rgba(148, 163, 184, 0.25)';
        ctx.lineWidth = 1.5;
        ctx.beginPath();
        ctx.moveTo(64, H - 110);
        ctx.lineTo(W - 64, H - 110);
        ctx.stroke();

        ctx.fillStyle = '#94a3b8';
        ctx.font = '600 22px ' + fontSans;
        ctx.fillText('由 Kown 互动盲测页纯前端离线生成 · 来测测你的 AI 眼力', 64, H - 62);
        const today = new Date();
        const dateStr = today.getFullYear() + '-' + String(today.getMonth() + 1).padStart(2, '0') + '-' + String(today.getDate()).padStart(2, '0');
        const dateW = ctx.measureText(dateStr).width;
        ctx.fillText(dateStr, W - 64 - dateW, H - 62);

        lastScorecardDataURL = canvas.toDataURL('image/png');
        if (preview) {
          preview.src = lastScorecardDataURL;
          preview.hidden = false;
        }
        if (dlBtn) dlBtn.disabled = false;
        if (shareBtn) shareBtn.disabled = false;
        if (statusEl) {
          statusEl.textContent = '✅ 战绩海报已生成（1080×1440 PNG）！可一键下载或调用系统分享。';
        }
      }

      const genBtn = document.getElementById('generate-scorecard-btn');
      if (genBtn) {
        genBtn.addEventListener('click', renderScorecardCanvas);
      }

      const dlBtn = document.getElementById('download-scorecard-btn');
      if (dlBtn) {
        dlBtn.addEventListener('click', () => {
          if (!lastScorecardDataURL) renderScorecardCanvas();
          if (!lastScorecardDataURL) return;
          const a = document.createElement('a');
          a.href = lastScorecardDataURL;
          a.download = 'kown-blind-battle-scorecard.png';
          document.body.appendChild(a);
          a.click();
          document.body.removeChild(a);
        });
      }

      const shareBtn = document.getElementById('share-scorecard-btn');
      if (shareBtn) {
        shareBtn.addEventListener('click', async () => {
          const statusEl = document.getElementById('scorecard-status');
          const canvas = document.getElementById('scorecard-canvas');
          if (!lastScorecardDataURL) renderScorecardCanvas();
          if (!canvas || !lastScorecardDataURL) return;

          const data = parseBattleData() || {};
          const voteKeys = Object.keys(votes);
          const pick = voteKeys.length > 0 ? votes[voteKeys[voteKeys.length - 1]] : null;
          const shareTitle = (data.title || 'Kown AI 盲测对战') + ' · 我的评审战绩卡';
          const shareText = pick
            ? ('我在 Kown 匿名盲测中盲选了「' + pick.alias + '」，揭晓真身是 ' + pick.real + '！来测测你会选哪家 AI？')
            : '来参加这场 Kown 多模型匿名盲测，看看你的眼力！';

          try {
            const blob = await new Promise(resolve => canvas.toBlob(resolve, 'image/png'));
            const file = blob ? new File([blob], 'kown-blind-battle-scorecard.png', { type: 'image/png' }) : null;
            if (file && navigator.canShare && navigator.canShare({ files: [file] })) {
              await navigator.share({ files: [file], title: shareTitle, text: shareText });
              if (statusEl) statusEl.textContent = '✅ 已调起系统分享发送战绩海报！';
              return;
            }
            if (navigator.share) {
              await navigator.share({ title: shareTitle, text: shareText, url: window.location.href });
              if (statusEl) statusEl.textContent = '✅ 已调起系统分享！';
              return;
            }
          } catch (err) {
            if (err && err.name === 'AbortError') return;
          }

          if (navigator.clipboard && navigator.clipboard.writeText) {
            try { await navigator.clipboard.writeText(shareText); } catch (_) {}
          }
          if (dlBtn) dlBtn.click();
          if (statusEl) statusEl.textContent = 'ℹ️ 当前浏览器不支持文件直传分享，已为你自动下载 PNG 并复制分享文案！';
        });
      }

      updateModelLabels(false);
    })();
    """
}
