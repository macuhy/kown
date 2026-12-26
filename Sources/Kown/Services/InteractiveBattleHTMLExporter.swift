import Foundation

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

    init(
        startInBlindMode: Bool = true,
        sanitization: ExportSanitizationOptions = ExportSanitizer.defaultOptions,
        includeScores: Bool = true,
        includeBracket: Bool = true,
        shareMetadata: SocialShareMetadata? = nil
    ) {
        self.startInBlindMode = startInBlindMode
        self.sanitization = sanitization
        self.includeScores = includeScores
        self.includeBracket = includeBracket
        self.shareMetadata = shareMetadata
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
        let (safeConv, initialReport) = ExportSanitizer.sanitizeConversation(conversation, options: options.sanitization)
        var report = initialReport
        let titleRaw = safeConv.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = titleRaw.isEmpty ? "Kown 多模型对战分享" : titleRaw

        var resolvedMeta = options.shareMetadata ?? SocialShareMetadata.derive(from: safeConv, isBattle: true)
        if options.shareMetadata != nil, options.sanitization.enabled {
            let cleanTitle = ExportSanitizer.sanitize(resolvedMeta.title, options: options.sanitization)
            let cleanDesc = ExportSanitizer.sanitize(resolvedMeta.description, options: options.sanitization)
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
        <body class="\(initialBodyClass)" data-mode="\(MiniMarkdown.escapeAttribute(safeConv.mode.rawValue))" data-blind-default="\(options.startInBlindMode ? "true" : "false")">
        <header class="hero">
          <div class="hero-inner">
            <div class="badge-row">
              <span class="mode-badge">\(MiniMarkdown.escape(safeConv.mode.localizedDisplayName)) · \(MiniMarkdown.escape(safeConv.mode.displayName))</span>
              <span class="meta-badge">\(safeConv.turns.count) 轮对战</span>
              <span class="meta-badge">\(uniqueModels.count) 个参赛模型</span>
              <span class="safeshare-badge">\(MiniMarkdown.escape(report.summaryText))</span>
            </div>
            <h1>\(MiniMarkdown.escape(title))</h1>
            <p class="hero-subtitle">单文件离线互动对战页 · 先盲测阅读并投出你的一票，再点击揭晓模型真实身份与评分。</p>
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
        </main>

        <footer class="footer">
          <p>由 <strong>Kown</strong> 生成 · 单文件零依赖互动对战页 · \(MiniMarkdown.escape(report.summaryText))</p>
        </footer>

        <script>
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

    // MARK: - Turn Rendering

    private static func renderTurnSection(
        turn: Turn,
        turnIndex: Int,
        mode: ConversationMode,
        options: InteractiveBattleExportOptions
    ) -> String {
        let ids = orderedIDs(turn)
        let aliases = aliasMap(for: ids)

        var html = """
        <section class="turn-card" data-turn-index="\(turnIndex)">
          <div class="turn-header">
            <span class="turn-pill">第 \(turnIndex + 1) 轮</span>
            <span class="turn-mode">\(MiniMarkdown.escape(mode.localizedDisplayName))</span>
          </div>
          <div class="prompt-box">
            <div class="prompt-label">提问</div>
            <div class="prompt-body">\(MiniMarkdown.toHTML(turn.prompt.isEmpty ? "_(空提问)_" : turn.prompt))</div>
          </div>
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

            // Response cards grid
            html += "<div class=\"battle-grid\" data-layout-target>\n"
            for (idx, pid) in ids.enumerated() {
                let realName = modelDisplayName(pid, in: turn)
                let alias = aliases[pid] ?? "模型 \(idx + 1)"
                let modelSlug = turn.providerSnapshot[pid]?.model ?? ""
                let bodyText = turn.errors[pid].flatMap { $0.isEmpty ? nil : "> 错误: \($0)" }
                    ?? turn.responses[pid]
                    ?? "_(无回答)_"
                let isWinner = isTurnWinner(pid: pid, turn: turn)
                let activeClass = idx == 0 ? " tab-active" : ""

                html += """
                  <article class="model-card\(activeClass)" id="turn-\(turnIndex)-model-\(idx)" data-turn="\(turnIndex)" data-model-index="\(idx)" data-winner="\(isWinner ? "true" : "false")">
                    <div class="model-card-head">
                      <div>
                        <h3 class="model-title">
                          <span class="model-name" data-real="\(MiniMarkdown.escapeAttribute(realName))" data-alias="\(MiniMarkdown.escapeAttribute(alias))">\(MiniMarkdown.escape(options.startInBlindMode ? alias : realName))</span>
                          \(isWinner ? "<span class=\"winner-badge reveal-only\">🏆 裁判胜出</span>" : "")
                        </h3>
                        <div class="model-sub reveal-only">\(MiniMarkdown.escape(modelSlug))</div>
                      </div>
                      <button type="button" class="vote-btn" data-vote-turn="\(turnIndex)" data-vote-alias="\(MiniMarkdown.escapeAttribute(alias))" data-vote-real="\(MiniMarkdown.escapeAttribute(realName))">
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

    // MARK: - Helpers

    private static func orderedIDs(_ turn: Turn) -> [String] {
        if !turn.panelOrder.isEmpty { return turn.panelOrder }
        return Array(turn.responses.keys).sorted()
    }

    private static func aliasMap(for ids: [String]) -> [String: String] {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        var map: [String: String] = [:]
        for (idx, pid) in ids.enumerated() {
            let suffix = idx < letters.count ? String(letters[idx]) : "\(idx + 1)"
            map[pid] = "模型 \(suffix)"
        }
        return map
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
    .mode-badge, .meta-badge, .safeshare-badge {
      font-size: 12px; font-weight: 700; padding: 4px 10px; border-radius: 999px;
    }
    .mode-badge { background: var(--accent); color: #fff; }
    .meta-badge { background: var(--surface); border: 1px solid var(--border); color: var(--muted); }
    .safeshare-badge { background: var(--win-soft); color: var(--win); }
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
    .turn-header { display: flex; align-items: center; gap: 8px; }
    .turn-pill { background: var(--accent-soft); color: var(--accent); font-weight: 800; font-size: 12px; padding: 3px 10px; border-radius: 999px; }
    .turn-mode { font-size: 12px; color: var(--muted); font-weight: 600; }
    .prompt-box { background: var(--surface-soft); border: 1px solid var(--border); border-radius: 14px; padding: 14px 16px; }
    .prompt-label { font-size: 11px; font-weight: 800; text-transform: uppercase; letter-spacing: 0.06em; color: var(--muted); margin-bottom: 4px; }
    .tab-strip { display: none; flex-wrap: wrap; gap: 8px; }
    body.layout-tabs .tab-strip { display: flex; }
    .tab-btn {
      border: 1px solid var(--border); background: var(--surface-soft); color: var(--text);
      padding: 7px 14px; border-radius: 999px; font-size: 13px; font-weight: 700; cursor: pointer;
    }
    .tab-btn.active { background: var(--accent); color: #fff; border-color: transparent; }
    .battle-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(300px, 1fr)); gap: 14px; }
    body.layout-tabs .battle-grid { display: block; }
    body.layout-tabs .model-card { display: none; }
    body.layout-tabs .model-card.tab-active { display: block; }
    .model-card {
      background: var(--surface-soft); border: 1px solid var(--border); border-radius: 16px;
      padding: 16px; display: flex; flex-direction: column; gap: 10px;
    }
    .model-card.voted { border-color: var(--accent); box-shadow: 0 0 0 2px var(--accent-soft); }
    .model-card-head { display: flex; justify-content: space-between; align-items: flex-start; gap: 10px; }
    .model-title { margin: 0; font-size: 16px; display: flex; flex-wrap: wrap; align-items: center; gap: 6px; }
    .model-sub { font-size: 12px; color: var(--muted); font-family: ui-monospace, SFMono-Regular, Menlo, monospace; }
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
    .footer { text-align: center; color: var(--muted); font-size: 12px; padding: 24px 16px 40px; border-top: 1px solid var(--border); }
    """

    private static let javascript = """
    (function() {
      let blindMode = document.body.classList.contains('blind-active');
      const votes = {};

      function updateModelLabels() {
        document.querySelectorAll('.model-name').forEach(el => {
          el.textContent = blindMode ? (el.dataset.alias || el.dataset.real) : (el.dataset.real || el.dataset.alias);
        });
        const btn = document.getElementById('toggle-blind-btn');
        if (btn) {
          btn.textContent = blindMode ? '🔓 揭晓模型身份' : '🎭 切回盲测猜模型模式';
        }
        document.body.classList.toggle('blind-active', blindMode);
        document.body.classList.toggle('revealed-active', !blindMode);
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
      }

      const toggleBtn = document.getElementById('toggle-blind-btn');
      if (toggleBtn) {
        toggleBtn.addEventListener('click', () => {
          blindMode = !blindMode;
          updateModelLabels();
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
          votes[turn] = { alias: btn.dataset.voteAlias, real: btn.dataset.voteReal };
          section.querySelectorAll('.vote-btn').forEach(b => {
            const isSel = b === btn;
            b.classList.toggle('voted', isSel);
            b.textContent = isSel ? '✅ 已投票' : '👍 投它一票';
          });
          section.querySelectorAll('.model-card').forEach(card => {
            card.classList.toggle('voted', card.contains(btn));
          });
          updateVoteSummary();
        });
      });

      updateModelLabels();
    })();
    """
}
