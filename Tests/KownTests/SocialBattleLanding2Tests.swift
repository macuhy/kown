import XCTest
@testable import Kown

/// 方向 09 全套单元测试：
/// 1. HTMLExporter & InteractiveBattleHTMLExporter OpenGraph / Twitter Card 社媒预览卡与严格离线 CSP；
/// 2. MiniMarkdown 链接含下划线/星号不损坏、危险 URL 拦截与 `</script>` 闭合注入防逃逸；
/// 3. 2~4 模型全阵容「四个 AI 盲猜谁是谁」、匿名「一眼看结论」、耗时指标与礼花翻转揭晓；
/// 4. 纯前端 Canvas 1080×1440「我的盲测评审战绩卡」一键生成下载与 Web Share API；
/// 5. HTMLExporter 阅读时长徽章与选中金句快捷复制条；
/// 6. GitHubPagesPublisher 强 slug 清洗、安全 URL 构造、白名单加密校验 XSS 净化与多平台社媒推广文案生成。
final class SocialBattleLanding2Tests: XCTestCase {

    // MARK: - 1. OpenGraph / Twitter Card 与严格 CSP（HTMLExporter）

    func testHTMLExporterInjectsOpenGraphTwitterCardsAndStrictOfflineCSP() {
        let pid = UUID().uuidString
        let turn = Turn(
            prompt: "如何设计高可用本地优先应用？",
            systemPrompt: "",
            responses: [pid: "建议采用 SQLite + CRDT 同步，并做好离线冲突回退策略。"],
            providerSnapshot: [pid: ProviderConfig(displayName: "Claude Sonnet", kind: .anthropic, model: "claude-sonnet-4-6")],
            panelOrder: [pid]
        )
        let conv = Conversation(title: "本地优先架构指南", mode: .direct, turns: [turn])

        let defaultRes = HTMLExporter.htmlWithReport(for: conv, sanitization: .safeDefault)
        let html = defaultRes.text
        XCTAssertTrue(html.contains("<meta http-equiv=\"Content-Security-Policy\""))
        XCTAssertTrue(html.contains("default-src 'none'"))
        XCTAssertTrue(html.contains("connect-src 'none'"))
        XCTAssertTrue(html.contains("object-src 'none'"))
        XCTAssertTrue(html.contains("base-uri 'none'"))
        XCTAssertTrue(html.contains("form-action 'none'"))
        XCTAssertTrue(html.contains("property=\"og:title\""))
        XCTAssertTrue(html.contains("property=\"og:description\""))
        XCTAssertTrue(html.contains("property=\"og:type\" content=\"article\""))
        XCTAssertTrue(html.contains("name=\"twitter:card\""))
        XCTAssertTrue(html.contains("name=\"twitter:title\""))
        XCTAssertTrue(html.contains("name=\"twitter:description\""))

        // 自定义社媒元数据：安全 HTTPS 链接透传，PII 自动脱敏，危险 javascript: 链接被丢弃
        let customMeta = SocialShareMetadata(
            title: "分享联系 13800138000 的架构心得",
            description: "邮箱 owner@example.com 整理的干货",
            type: "article",
            url: "https://octocat.github.io/kown-pages/pages/local-first.html",
            imageURL: "javascript:alert(1)",
            twitterCard: "summary_large_image"
        )
        let customRes = HTMLExporter.htmlWithReport(for: conv, sanitization: .safeDefault, shareMetadata: customMeta)
        XCTAssertTrue(customRes.text.contains("property=\"og:url\" content=\"https://octocat.github.io/kown-pages/pages/local-first.html\""))
        XCTAssertTrue(customRes.text.contains("rel=\"canonical\" href=\"https://octocat.github.io/kown-pages/pages/local-first.html\""))
        XCTAssertFalse(customRes.text.contains("javascript:alert(1)"))
        XCTAssertFalse(customRes.text.contains("13800138000"))
        XCTAssertFalse(customRes.text.contains("owner@example.com"))
    }

    // MARK: - 2. OpenGraph / Twitter Card 与严格 CSP（InteractiveBattleHTMLExporter）

    func testInteractiveBattleExporterInjectsOpenGraphTwitterCardsAndStrictCSP() {
        let entries = [
            BattleModelEntry(displayName: "Claude Sonnet", modelName: "claude-sonnet-4-6", responseText: "推荐先做模块化单体。"),
            BattleModelEntry(displayName: "GPT-4o", modelName: "gpt-4o", responseText: "小团队先用单体更快交付。")
        ]
        let meta = SocialShareMetadata(
            title: "单体 vs 微服务盲测对决",
            description: "2 家 AI 匿名同台竞技，投票揭晓谁是谁！",
            type: "website",
            url: "https://demo.github.io/kown-pages/pages/arch-battle.html",
            imageURL: "https://demo.github.io/kown-pages/og/arch.png",
            twitterCard: "summary_large_image"
        )
        let res = InteractiveBattleHTMLExporter.exportLineup(
            title: "单体 vs 微服务",
            prompt: "5 人小团队要做新项目，应该直接上微服务吗？",
            entries: entries,
            options: InteractiveBattleExportOptions(shareMetadata: meta)
        )

        XCTAssertTrue(res.html.contains("<meta http-equiv=\"Content-Security-Policy\""))
        XCTAssertTrue(res.html.contains("default-src 'none'"))
        XCTAssertTrue(res.html.contains("img-src data: blob:"))
        XCTAssertTrue(res.html.contains("connect-src 'none'"))
        XCTAssertTrue(res.html.contains("property=\"og:title\" content=\"单体 vs 微服务盲测对决\""))
        XCTAssertTrue(res.html.contains("property=\"og:type\" content=\"website\""))
        XCTAssertTrue(res.html.contains("property=\"og:image\" content=\"https://demo.github.io/kown-pages/og/arch.png\""))
        XCTAssertTrue(res.html.contains("name=\"twitter:card\" content=\"summary_large_image\""))
        XCTAssertTrue(res.html.contains("name=\"twitter:image\" content=\"https://demo.github.io/kown-pages/og/arch.png\""))
        XCTAssertFalse(res.html.contains("https://cdn."))
    }

    // MARK: - 3. MiniMarkdown 链接含下划线/星号保护与危险协议拦截

    func testMiniMarkdownPreservesUnderscoresAndStarsInsideLinksAndBlocksUnsafeURLs() {
        let linkMD = "查看 [API **核心** 文档](https://example.com/docs/my__pkg__v2?mode=a*b*c&foo_bar=1) 与 `code__id` 以及 snake__case__var 和 __真实加粗__。"
        let rendered = MiniMarkdown.inline(linkMD)

        // URL 内的 __ 与 * 必须完整保留，不得被破坏成 <strong> 或 <em>
        XCTAssertTrue(rendered.contains("href=\"https://example.com/docs/my__pkg__v2?mode=a*b*c&amp;foo_bar=1\""))
        XCTAssertTrue(rendered.contains("rel=\"noopener noreferrer\""))
        XCTAssertTrue(rendered.contains("API <strong>核心</strong> 文档"))
        XCTAssertTrue(rendered.contains("<code>code__id</code>"))
        // 词内双下划线不误伤，独立双下划线正常加粗
        XCTAssertTrue(rendered.contains("snake__case__var"))
        XCTAssertFalse(rendered.contains("snake<strong>case</strong>var"))
        XCTAssertTrue(rendered.contains("<strong>真实加粗</strong>"))

        // 拦截 javascript: 与含引号/空白的注入链接
        let evilJS = MiniMarkdown.inline("[点我](javascript:alert(1))")
        XCTAssertFalse(evilJS.contains("<a "))
        let evilAttr = MiniMarkdown.inline("[注入](https://evil.com\" onclick=\"alert(1))")
        XCTAssertFalse(evilAttr.contains("<a "))
    }

    // MARK: - 4. `</script>` 闭合注入防逃逸

    func testScriptClosingTagInjectionEscapedInHTMLExporterAndBattlePage() throws {
        let payload = "</script><script>alert('xss')</script></SCRIPT ><!--evil-->"
        let entries = [
            BattleModelEntry(
                displayName: "Model \(payload)",
                modelName: "m-1",
                responseText: "测试闭合逃逸：\(payload)"
            ),
            BattleModelEntry(
                displayName: "SafeModel",
                modelName: "m-2",
                responseText: "正常回复内容。"
            )
        ]

        let battle = InteractiveBattleHTMLExporter.exportLineup(
            title: "安全测试 \(payload)",
            prompt: "尝试注入 \(payload)",
            entries: entries,
            options: InteractiveBattleExportOptions(sanitization: .disabled)
        )

        // HTML 与 JSON 载荷中绝不能出现未转义的恶意闭合注入串
        XCTAssertFalse(battle.html.contains("</script><script>alert('xss')</script>"))
        XCTAssertFalse(battle.html.contains("<script>alert('xss')</script>"))

        // 提取 <script type="application/json" id="kown-battle-data">...</script> 并验证 JSON 可正常解析
        let startMarker = "<script type=\"application/json\" id=\"kown-battle-data\">"
        let startRange = try XCTUnwrap(battle.html.range(of: startMarker))
        let tail = battle.html[startRange.upperBound...]
        let endRange = try XCTUnwrap(tail.range(of: "</script>"))
        let jsonSlice = String(tail[..<endRange.lowerBound])
        XCTAssertFalse(jsonSlice.lowercased().contains("</script"))
        XCTAssertTrue(jsonSlice.contains("\\u003c/script\\u003e"))
        let parsed = try JSONSerialization.jsonObject(with: Data(jsonSlice.utf8)) as? [String: Any]
        XCTAssertNotNil(parsed)

        // safeInlineScript 自身也会把任意大小写 </script 与 <!-- 彻底中和
        let neutralized = MiniMarkdown.safeInlineScript("const x = '</ScRiPt><!--hi';")
        XCTAssertFalse(neutralized.lowercased().contains("</script"))
        XCTAssertFalse(neutralized.contains("<!--"))
    }

    // MARK: - 5. 4 模型全阵容「四个 AI 盲猜谁是谁」、匿名「一眼看结论」、耗时指标与礼花动效

    func testFourModelBlindBattleLineupGlanceSummaryAndRevealMetrics() {
        let p1 = UUID().uuidString
        let p2 = UUID().uuidString
        let p3 = UUID().uuidString
        let p4 = UUID().uuidString

        let entries = [
            BattleModelEntry(
                id: p1,
                displayName: "OpenAI GPT-4o",
                modelName: "gpt-4o",
                responseText: "不能吃。米饭常温放置超过 2 小时就容易滋生蜡样芽孢杆菌。",
                latencyMs: 820,
                tokenUsage: TurnTokenUsage(input: 60, output: 120)
            ),
            BattleModelEntry(
                id: p2,
                displayName: "Claude Sonnet",
                modelName: "claude-sonnet-4-6",
                responseText: "不能吃。耐热毒素普通加热也去不掉，直接倒掉最安全。",
                latencyMs: 1150,
                tokenUsage: TurnTokenUsage(input: 60, output: 140)
            ),
            BattleModelEntry(
                id: p3,
                displayName: "Gemini 2.5 Pro",
                modelName: "gemini-2.5-pro",
                responseText: "不能吃。即使闻着没酸味也存在食物中毒风险。",
                latencyMs: 1480,
                tokenUsage: TurnTokenUsage(input: 60, output: 130)
            ),
            BattleModelEntry(
                id: p4,
                displayName: "DeepSeek Chat",
                modelName: "deepseek-chat",
                responseText: "能吃，如果室内温度偏低且彻底高温复热一般问题不大。",
                latencyMs: 990,
                tokenUsage: TurnTokenUsage(input: 60, output: 110)
            )
        ]

        let res = InteractiveBattleHTMLExporter.exportLineup(
            title: "隔夜米饭大盲测",
            prompt: "米饭在台面放了一整晚，还能吃吗？",
            entries: entries,
            mode: .council,
            verdictWinnerID: p2,
            verdictRationale: "明确点出耐热毒素机制。",
            options: InteractiveBattleExportOptions(startInBlindMode: true, showGlanceSummary: true, autoRevealOnVote: true)
        )

        XCTAssertEqual(res.modelCount, 4)
        XCTAssertEqual(res.turnCount, 1)
        XCTAssertTrue(res.html.contains("四个 AI 盲猜谁是谁"))
        XCTAssertTrue(res.html.contains("battle-grid-4"))
        XCTAssertTrue(res.html.contains("data-roster-count=\"4\""))
        XCTAssertTrue(res.html.contains("模型 A"))
        XCTAssertTrue(res.html.contains("模型 B"))
        XCTAssertTrue(res.html.contains("模型 C"))
        XCTAssertTrue(res.html.contains("模型 D"))
        // 匿名版「一眼看结论」核心观点摘要
        XCTAssertTrue(res.html.contains("glance-board"))
        XCTAssertTrue(res.html.contains("一眼看结论"))
        XCTAssertTrue(res.html.contains("data-glance-count=\"4\""))
        // 耗时指标与最快模型徽章 + 翻转礼花动效
        XCTAssertTrue(res.html.contains("820ms · 最快"))
        XCTAssertTrue(res.html.contains("1.15s"))
        XCTAssertTrue(res.html.contains("1.48s"))
        XCTAssertTrue(res.html.contains("kown-confetti-canvas"))
        XCTAssertTrue(res.html.contains("cardFlipReveal"))
        XCTAssertTrue(res.html.contains("launchConfetti"))
        XCTAssertTrue(res.html.contains("data-auto-reveal=\"true\""))
    }

    // MARK: - 6. 双模型向后兼容与三模型阵列 / 隐藏速览开关

    func testTwoAndThreeModelLineupCompatibilityAndOptionalGlanceToggle() {
        let twoEntries = [
            BattleModelEntry(displayName: "ModelOne", modelName: "m1", responseText: "推荐直接升级。", latencyMs: 650),
            BattleModelEntry(displayName: "ModelTwo", modelName: "m2", responseText: "建议观望一版。", latencyMs: 910)
        ]
        let twoRes = InteractiveBattleHTMLExporter.exportLineup(
            title: "双模型对比",
            prompt: "现在值得升级吗？",
            entries: twoEntries,
            options: InteractiveBattleExportOptions(showGlanceSummary: false)
        )
        XCTAssertEqual(twoRes.modelCount, 2)
        XCTAssertTrue(twoRes.html.contains("battle-grid-2"))
        XCTAssertFalse(twoRes.html.contains("class=\"glance-board\""))

        let threeEntries = [
            BattleModelEntry(displayName: "M1", responseText: "推荐方案一。"),
            BattleModelEntry(displayName: "M2", responseText: "推荐方案一，成本低。"),
            BattleModelEntry(displayName: "M3", responseText: "不推荐，维护复杂。")
        ]
        let threeRes = InteractiveBattleHTMLExporter.exportLineup(
            title: "三模型擂台",
            prompt: "推荐用方案一吗？",
            entries: threeEntries
        )
        XCTAssertEqual(threeRes.modelCount, 3)
        XCTAssertTrue(threeRes.html.contains("battle-grid-3"))
        XCTAssertTrue(threeRes.html.contains("3 个 AI 盲猜谁是谁"))
        XCTAssertTrue(threeRes.html.contains("glance-grid-3"))
    }

    // MARK: - 7. 纯前端 Canvas「我的盲测评审战绩卡」一键生成下载与 Web Share API

    func testBattleHTMLIncludesOfflineCanvasScorecardGeneratorAndWebShare() {
        let entries = [
            BattleModelEntry(displayName: "Claude Sonnet", modelName: "claude-sonnet-4-6", responseText: "先做单机版验证留存。", latencyMs: 900),
            BattleModelEntry(displayName: "GPT-4o", modelName: "gpt-4o", responseText: "先打磨核心闭环再扩功能。", latencyMs: 780)
        ]

        let enabledRes = InteractiveBattleHTMLExporter.exportLineup(
            title: "MVP 产品节奏盲测",
            prompt: "独立开发者第一版应该做什么？",
            entries: entries,
            options: InteractiveBattleExportOptions(enableScorecardGenerator: true)
        )
        XCTAssertTrue(enabledRes.html.contains("id=\"scorecard-panel\""))
        XCTAssertTrue(enabledRes.html.contains("生成我的评审战绩海报"))
        XCTAssertTrue(enabledRes.html.contains("id=\"scorecard-canvas\" width=\"1080\" height=\"1440\""))
        XCTAssertTrue(enabledRes.html.contains("id=\"download-scorecard-btn\""))
        XCTAssertTrue(enabledRes.html.contains("id=\"share-scorecard-btn\""))
        XCTAssertTrue(enabledRes.html.contains("toDataURL('image/png')"))
        XCTAssertTrue(enabledRes.html.contains("navigator.canShare"))
        XCTAssertTrue(enabledRes.html.contains("navigator.share"))
        XCTAssertTrue(enabledRes.html.contains("kown-blind-battle-scorecard.png"))

        let disabledRes = InteractiveBattleHTMLExporter.exportLineup(
            title: "关闭战绩卡测试",
            prompt: "测试",
            entries: entries,
            options: InteractiveBattleExportOptions(enableScorecardGenerator: false)
        )
        XCTAssertFalse(disabledRes.html.contains("id=\"scorecard-panel\""))
    }

    // MARK: - 8. HTMLExporter 阅读时长徽章与选中金句快捷复制条

    func testHTMLExporterReadingStatsBadgeAndQuoteCopyToolbar() {
        let shortStats = HTMLExporter.estimateReadingStats(for: "短句测试")
        XCTAssertEqual(shortStats.estimatedMinutes, 1)
        XCTAssertTrue(shortStats.badgeText.contains("约 1 分钟阅读"))

        let longChinese = String(repeating: "多模型协同思考能够显著降低单一模型的幻觉风险并提升决策质量。", count: 40)
        let longStats = HTMLExporter.estimateReadingStats(for: longChinese)
        XCTAssertGreaterThanOrEqual(longStats.estimatedMinutes, 3)
        XCTAssertGreaterThan(longStats.cjkCount, 1000)

        let pid = UUID().uuidString
        let turn = Turn(
            prompt: "总结多模型对比的核心价值",
            systemPrompt: "",
            responses: [pid: longChinese],
            providerSnapshot: [pid: ProviderConfig(displayName: "Claude", kind: .anthropic)],
            panelOrder: [pid]
        )
        let conv = Conversation(title: "多模型决策洞察", mode: .council, turns: [turn])
        let html = HTMLExporter.html(for: conv, sanitization: .safeDefault)

        XCTAssertTrue(html.contains("class=\"kown-reading-bar\""))
        XCTAssertTrue(html.contains("data-reading-minutes="))
        XCTAssertTrue(html.contains("分钟阅读"))
        XCTAssertTrue(html.contains("id=\"kown-quote-bar\""))
        XCTAssertTrue(html.contains("data-quote-action=\"copy\""))
        XCTAssertTrue(html.contains("data-quote-action=\"social\""))
        XCTAssertTrue(html.contains("复制金句"))
        XCTAssertTrue(html.contains("复制社媒引文"))
        XCTAssertTrue(html.contains("data-kown-builtin=\"reader\""))
    }

    // MARK: - 9. GitHubPagesPublisher 强 slug 清洗与安全 URL 构造

    func testGitHubPagesPublisherSanitizesSlugAndConstructsSafeURL() throws {
        XCTAssertEqual(GitHubPagesPublisher.normalizedSlug("../../etc/passwd"), "etc-passwd")
        XCTAssertEqual(GitHubPagesPublisher.normalizedSlug("My Battle?x=1#top"), "my-battle-x-1-top")
        let fallback = GitHubPagesPublisher.normalizedSlug("   ///   ", fallbackSeed: "seed-42")
        XCTAssertTrue(fallback.hasPrefix("page-"))
        XCTAssertEqual(fallback.count, 13)

        let safeURL = try GitHubPagesPublisher.buildSafePageURL(owner: "OctoCat-99", slug: "../AI Battle! 2026")
        XCTAssertEqual(safeURL, "https://octocat-99.github.io/kown-pages/pages/ai-battle-2026.html")

        // 非法用户名拦截（防止 host 注入 / 路径穿越）
        XCTAssertThrowsError(try GitHubPagesPublisher.buildSafePageURL(owner: "evil.com/path", slug: "demo"))
        XCTAssertThrowsError(try GitHubPagesPublisher.buildSafePageURL(owner: "bad owner", slug: "demo"))
        XCTAssertThrowsError(try GitHubPagesPublisher.buildSafePageURL(owner: "-leading", slug: "demo"))
        XCTAssertThrowsError(try GitHubPagesPublisher.buildSafePageURL(owner: "a--b", slug: "demo"))
    }

    // MARK: - 10. GitHubPagesPublisher XSS 清洗与白名单内建对战页/阅读页保护闭环

    func testGitHubPagesPublisherStripsXSSWhilePreservingWhitelistedKownPages() {
        // 1) 普通外部 HTML：所有 <script> / on* 事件 / javascript: / data:text/html / iframe / meta refresh 全部剥离
        let dirtyHTML = """
        <html><head><meta http-equiv="refresh" content="0;url=https://evil.com"></head>
        <body onload="alert(0)">
          <script>alert(1)</script>
          <script onload="alert(2)">console.log(2)</script>
          <img src="x" onerror="alert(3)">
          <a href="javascript:alert(4)">JS Link</a>
          <a href="data:text/html,<script>alert(5)</script>">Data Link</a>
          <iframe src="https://evil.com"></iframe>
          <p>安全正文内容</p>
        </body></html>
        """
        let cleanResult = GitHubPagesPublisher.sanitizeHTMLForXSS(dirtyHTML)
        XCTAssertGreaterThanOrEqual(cleanResult.strippedScriptCount, 2)
        XCTAssertGreaterThanOrEqual(cleanResult.strippedEventHandlerCount, 4)
        XCTAssertGreaterThanOrEqual(cleanResult.strippedDangerousTagCount, 2)
        XCTAssertEqual(cleanResult.preservedWhitelistedScriptCount, 0)
        XCTAssertFalse(cleanResult.html.lowercased().contains("<script"))
        XCTAssertFalse(cleanResult.html.lowercased().contains("onerror="))
        XCTAssertFalse(cleanResult.html.lowercased().contains("onload="))
        XCTAssertFalse(cleanResult.html.lowercased().contains("javascript:"))
        XCTAssertFalse(cleanResult.html.lowercased().contains("data:text/html"))
        XCTAssertFalse(cleanResult.html.lowercased().contains("<iframe"))
        XCTAssertTrue(cleanResult.html.contains("安全正文内容"))

        // 2) 白名单 Kown 互动对战页：保留自身带完整性签名的受控内联脚本与 JSON 数据块，同时剥离混入的攻击载荷
        let battleHTML = InteractiveBattleHTMLExporter.exportLineup(
            title: "安全闭环盲测",
            prompt: "对比两家模型",
            entries: [
                BattleModelEntry(displayName: "Claude", responseText: "观点一。"),
                BattleModelEntry(displayName: "GPT-4o", responseText: "观点二。")
            ]
        ).html
        let tamperedBattleHTML = battleHTML.replacingOccurrences(
            of: "</body>",
            with: "<script>alert('injected')</script><img src=\"x\" onerror=\"alert('img')\"></body>"
        )
        let battleClean = GitHubPagesPublisher.sanitizeHTMLForXSS(tamperedBattleHTML)
        XCTAssertEqual(battleClean.strippedScriptCount, 1)
        XCTAssertEqual(battleClean.strippedEventHandlerCount, 1)
        XCTAssertEqual(battleClean.preservedWhitelistedScriptCount, 2)
        XCTAssertFalse(battleClean.html.contains("alert('injected')"))
        XCTAssertFalse(battleClean.html.contains("onerror="))
        XCTAssertTrue(battleClean.html.contains("data-kown-builtin=\"battle\""))
        XCTAssertTrue(battleClean.html.contains("id=\"kown-battle-data\""))

        // 3) 白名单 Kown HTMLExporter 阅读页经过 prepareHTMLForPublish 同时完成 XSS 放行 + PII 脱敏
        let pid = UUID().uuidString
        let conv = Conversation(
            title: "测试快照",
            mode: .direct,
            turns: [Turn(prompt: "联系 13900139000", systemPrompt: "", responses: [pid: "收到。"], providerSnapshot: [pid: ProviderConfig(displayName: "GPT", kind: .openAICompatible)], panelOrder: [pid])]
        )
        let readerHTML = HTMLExporter.html(for: conv, sanitization: .disabled)
        let preparedReader = GitHubPagesPublisher.prepareHTMLForPublish(readerHTML, sanitization: .safeDefault)
        XCTAssertTrue(preparedReader.report.hasSensitiveContent)
        XCTAssertFalse(preparedReader.text.contains("13900139000"))
        XCTAssertTrue(preparedReader.text.contains("data-kown-builtin=\"reader\""))
    }

    // MARK: - 11. 伪造白名单属性与签名必须被拦截

    func testForgedBuiltinScriptTagIsRejectedByPublisherXSSSanitizer() {
        let forgedHTML = """
        <!DOCTYPE html>
        <html>
        <head><meta name="generator" content="Kown Interactive Battle Exporter"></head>
        <body>
          <script data-kown-builtin="battle" data-kown-sig="000000000000000000000000">alert('forged-sig')</script>
          <script data-kown-builtin="battle" src="https://evil.com/evil.js"></script>
          <script data-kown-builtin="battle" onload="alert('event')">console.log(1)</script>
          <p>正常内容</p>
        </body>
        </html>
        """
        let res = GitHubPagesPublisher.sanitizeHTMLForXSS(forgedHTML)
        XCTAssertEqual(res.preservedWhitelistedScriptCount, 0)
        XCTAssertEqual(res.strippedScriptCount, 3)
        XCTAssertFalse(res.html.lowercased().contains("<script"))
        XCTAssertTrue(res.html.contains("正常内容"))
    }

    // MARK: - 12. 多平台社媒推广短文案一键生成

    func testGitHubPagesPublisherGeneratesMultiPlatformSocialPromoCopies() {
        let url = "https://octocat.github.io/kown-pages/pages/rice-battle.html"
        let copies = GitHubPagesPublisher.generateAllSocialPromoCopies(
            title: "隔夜米饭还能吃吗",
            pageURL: url,
            modelCount: 4,
            highlight: "3 个说不能，D 说能",
            isBlindBattle: true
        )

        XCTAssertEqual(copies.count, GitHubPagesPublisher.SocialPromoPlatform.allCases.count)
        for copy in copies {
            XCTAssertFalse(copy.headline.isEmpty)
            XCTAssertFalse(copy.body.isEmpty)
            XCTAssertFalse(copy.hashtags.isEmpty)
            XCTAssertEqual(copy.shareURL, url)
            XCTAssertTrue(copy.fullText.contains(url))
            XCTAssertTrue(copy.fullText.contains("隔夜米饭还能吃吗"))
        }

        // 传入非法 javascript: 链接时自动清空，避免推广文案携带危险协议
        let unsafeCopy = GitHubPagesPublisher.generateSocialPromoCopy(
            platform: .weibo,
            title: "安全测试",
            pageURL: "javascript:alert(1)"
        )
        XCTAssertTrue(unsafeCopy.shareURL.isEmpty)
        XCTAssertFalse(unsafeCopy.fullText.contains("javascript:"))
    }
}
