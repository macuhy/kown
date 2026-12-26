import XCTest
@testable import Kown

/// 覆盖方向 5B 核心能力：
/// 1. 60 秒智能粘贴 API Key 前缀识别与厂商匹配；
/// 2. Workspace Hub 四大分区分组、活跃会话上下文透传与 Lite/Pro 渐进模式；
/// 3. `.kownbot` 序列化向后兼容、脱敏导入导出与 `{{变量}}` 小程序表单渲染；
/// 4. SafeShare `ExportSanitizer` PII 脱敏防护（Markdown / HTML / JSON / GitHub Pages）；
/// 5. 互动多模型对战单文件 HTML 盲测猜模型、评分条与淘汰赛对阵图生成；
/// 6. Markdown 表格 & Structured JSON 转 UTF-8 BOM CSV 与 TSV 导出。
final class WorkspaceBotsAndSafeShareTests: XCTestCase {

    // MARK: - 1. API Key 前缀智能识别

    func testAPIKeySmartDetectorExactPrefixes() throws {
        let anthropic = try XCTUnwrap(APIKeySmartDetector.detect(apiKey: "sk-ant-api03-abcdef1234567890"))
        XCTAssertEqual(anthropic.matched.kind, .anthropic)
        XCTAssertEqual(anthropic.matched.baseURL, "https://api.anthropic.com/v1")
        XCTAssertEqual(anthropic.confidence, .exactPrefix)

        let gemini = try XCTUnwrap(APIKeySmartDetector.detect(apiKey: "AIzaSyD1234567890abcdefghijk"))
        XCTAssertEqual(gemini.matched.kind, .gemini)
        XCTAssertEqual(gemini.matched.baseURL, "https://generativelanguage.googleapis.com/v1beta")
        XCTAssertEqual(gemini.confidence, .exactPrefix)

        let openRouter = try XCTUnwrap(APIKeySmartDetector.detect(apiKey: "sk-or-v1-0123456789abcdef0123456789"))
        XCTAssertEqual(openRouter.matched.kind, .openAICompatible)
        XCTAssertEqual(openRouter.matched.vendor, "openrouter")
        XCTAssertEqual(openRouter.matched.baseURL, "https://openrouter.ai/api/v1")
        XCTAssertEqual(openRouter.confidence, .exactPrefix)

        let openAIProj = try XCTUnwrap(APIKeySmartDetector.detect(apiKey: "sk-proj-abcdef1234567890abcdef"))
        XCTAssertEqual(openAIProj.matched.vendor, "openai")
        XCTAssertEqual(openAIProj.confidence, .exactPrefix)
    }

    func testAPIKeySmartDetectorDomesticVendorsAndAmbiguousSK() throws {
        // 32 位十六进制 sk- 优先推荐 DeepSeek 并附带国内厂商一键切换候选
        let deepSeek = try XCTUnwrap(APIKeySmartDetector.detect(apiKey: "sk-0123456789abcdef0123456789abcdef"))
        XCTAssertEqual(deepSeek.matched.vendor, "deepseek")
        XCTAssertEqual(deepSeek.matched.baseURL, "https://api.deepseek.com/v1")
        XCTAssertEqual(deepSeek.confidence, .ambiguousOpenAICompatible)
        XCTAssertTrue(deepSeek.alternatives.contains(where: { $0.vendor == "openai" }))
        XCTAssertTrue(deepSeek.alternatives.contains(where: { $0.vendor == "qwen" }))
        XCTAssertTrue(deepSeek.alternatives.contains(where: { $0.vendor == "kimi" }))

        // 智谱 GLM: <hex>.<secret>
        let glm = try XCTUnwrap(APIKeySmartDetector.detect(apiKey: "0123456789abcdef0123456789abcdef.AbCdEfGhIjKlMnOp"))
        XCTAssertEqual(glm.matched.vendor, "glm")
        XCTAssertEqual(glm.matched.baseURL, "https://open.bigmodel.cn/api/paas/v4")
        XCTAssertEqual(glm.confidence, .patternMatch)

        // 通用 sk- 默认推荐 OpenAI 并提供 DeepSeek 等切换项
        let genericSK = try XCTUnwrap(APIKeySmartDetector.detect(apiKey: "sk-liveTestKeyWithout32HexSuffix999"))
        XCTAssertEqual(genericSK.matched.vendor, "openai")
        XCTAssertTrue(genericSK.alternatives.contains(where: { $0.vendor == "deepseek" }))

        // 空串返回 nil
        XCTAssertNil(APIKeySmartDetector.detect(apiKey: "   \n  "))
    }

    // MARK: - 2. Workspace Hub 分区与活跃会话上下文透传

    func testWorkspaceHubSectionsCoverAllToolsUniquelyAndPassLiveContext() {
        XCTAssertEqual(WorkspaceHubSection.allCases.count, 4)
        var seen = Set<WorkspaceHubTool>()
        for section in WorkspaceHubSection.allCases {
            XCTAssertFalse(section.tools.isEmpty)
            for tool in section.tools {
                XCTAssertEqual(tool.section, section)
                XCTAssertTrue(seen.insert(tool).inserted)
            }
        }
        XCTAssertEqual(seen, Set(WorkspaceHubTool.allCases))

        // 空上下文回退示例态
        let fallbackCtx = WorkspaceHubContext.build(from: nil)
        XCTAssertFalse(fallbackCtx.isLiveContext)
        XCTAssertEqual(fallbackCtx.turnCount, 0)

        // 活跃会话上下文直传
        let pid = UUID().uuidString
        let turn = Turn(
            prompt: "整理本季度技术架构评审结论",
            systemPrompt: "",
            responses: [pid: "| 模块 | 状态 |\n|---|---|\n| 网关 | 已上线 |"],
            chairSummary: "网关已上线，下一步聚焦可观测性。",
            providerSnapshot: [pid: ProviderConfig(displayName: "Claude", kind: .anthropic)],
            panelOrder: [pid]
        )
        let conv = Conversation(title: "Q4 架构评审", mode: .council, turns: [turn])
        let liveCtx = WorkspaceHubContext.build(from: conv)
        XCTAssertTrue(liveCtx.isLiveContext)
        XCTAssertEqual(liveCtx.title, "Q4 架构评审")
        XCTAssertEqual(liveCtx.mode, .council)
        XCTAssertEqual(liveCtx.turnCount, 1)
        XCTAssertEqual(liveCtx.extractedTableCount, 1)
        XCTAssertTrue(liveCtx.supportsInteractiveBattle)
        XCTAssertTrue(liveCtx.meetingTranscript.contains("整理本季度技术架构评审结论"))

        // Lite 模式页签集合是全部设置的真子集
        XCTAssertFalse(KownExperienceMode.liteSettingsTabs.isEmpty)
        XCTAssertLessThan(KownExperienceMode.liteSettingsTabs.count, SettingsView.Tab.allCases.count)
    }

    // MARK: - 3. Persona 扩展向后兼容、变量表单渲染与 .kownbot 脱敏导入导出

    func testPersonaBackwardCompatibleDecodingWithLegacyJSON() throws {
        let legacyID = UUID()
        let legacyJSON = """
        {
          "id": "\(legacyID.uuidString)",
          "name": "老版本翻译官",
          "icon": "🌐",
          "summary": "旧版存档",
          "systemPrompt": "请准确翻译",
          "enableWebSearch": false,
          "enableDeviceTools": false,
          "enableMCP": false,
          "skillIDs": [],
          "memoryEnabled": true
        }
        """
        let decoded = try JSONDecoder().decode(Persona.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.id, legacyID)
        XCTAssertEqual(decoded.name, "老版本翻译官")
        XCTAssertFalse(decoded.pinnedToSidebar)
        XCTAssertNil(decoded.preferredMode)
        XCTAssertNil(decoded.panelProviderIDs)
        XCTAssertNil(decoded.chairProviderID)
        XCTAssertNil(decoded.mcpServerIDs)
        XCTAssertTrue(decoded.starterPrompts.isEmpty)
        XCTAssertTrue(decoded.formFields.isEmpty)
        XCTAssertFalse(decoded.hasMiniAppForm)
    }

    func testPersonaMiniAppFormVariableRenderingAndValidation() {
        let bot = Persona(
            name: "周报生成器",
            icon: "📝",
            summary: "按结构化表单生成周报",
            systemPrompt: "你是资深研发总监，请输出清晰周报。",
            pinnedToSidebar: true,
            preferredMode: .direct,
            starterPrompts: ["为{{team}}生成{{period}}周报，重点关注{{focus}}"],
            formFields: [
                MiniAppFormField(key: "team", label: "团队", defaultValue: "基础架构组", required: true),
                MiniAppFormField(key: "period", label: "周期", kind: .select, options: ["本周", "本月"], defaultValue: "本周", required: true),
                MiniAppFormField(key: "focus", label: "核心亮点", kind: .multiline, required: true)
            ]
        )

        XCTAssertTrue(bot.hasMiniAppForm)
        XCTAssertEqual(bot.extractedTemplateVariables, ["team", "period", "focus"])

        // 缺少必填项 focus 时被检出
        let missing = bot.missingRequiredFields(values: ["team": "移动端"])
        XCTAssertEqual(missing.map(\.key), ["focus"])

        // 渲染时未填项自动回退 defaultValue
        let rendered = bot.renderFormPrompt(values: ["focus": "完成 10 路并发上线"])
        XCTAssertEqual(rendered, "为基础架构组生成本周周报，重点关注完成 10 路并发上线")
    }

    func testKownBotPackageSanitizesPIIAndStripsLocalBindingsOnExportImport() throws {
        let localProvider = UUID()
        let localChair = UUID()
        let localMCP = UUID()
        let localSkill = UUID()
        let localFolder = UUID()

        let bot = Persona(
            name: "架构顾问",
            icon: "🏛️",
            summary: "联系邮箱 architect@company.com",
            systemPrompt: "我是架构顾问，紧急联系手机 13812345678，密钥 sk-ant-secret1234567890。",
            providerID: localProvider,
            modelOverride: "claude-sonnet-4-6",
            enableWebSearch: true,
            enableMCP: true,
            skillIDs: [localSkill],
            knowledgeFolderID: localFolder,
            pinnedToSidebar: true,
            preferredMode: .council,
            panelProviderIDs: [localProvider],
            chairProviderID: localChair,
            mcpServerIDs: [localMCP],
            starterPrompts: ["评审 {{system}} 架构"],
            formFields: [MiniAppFormField(key: "system", label: "目标系统", required: true)]
        )

        let (pkg, report) = bot.exportKownBotPackage(sanitization: .safeDefault)
        XCTAssertTrue(report.hasSensitiveContent)
        XCTAssertGreaterThanOrEqual(report.totalHits, 3)
        XCTAssertFalse(pkg.summary.contains("architect@company.com"))
        XCTAssertFalse(pkg.systemPrompt.contains("13812345678"))
        XCTAssertFalse(pkg.systemPrompt.contains("sk-ant-secret1234567890"))

        let jsonData = try bot.exportKownBotJSON(sanitization: .safeDefault)
        let jsonText = try XCTUnwrap(String(data: jsonData, encoding: .utf8))
        // 确认本机 UUID 未泄露进 .kownbot 包
        XCTAssertFalse(jsonText.contains(localProvider.uuidString))
        XCTAssertFalse(jsonText.contains(localChair.uuidString))
        XCTAssertFalse(jsonText.contains(localMCP.uuidString))
        XCTAssertFalse(jsonText.contains(localSkill.uuidString))
        XCTAssertFalse(jsonText.contains(localFolder.uuidString))

        // 导入后获得全新 UUID 并保留便携能力配置
        let imported = try Persona.importKownBotJSON(jsonData)
        XCTAssertNotEqual(imported.id, bot.id)
        XCTAssertEqual(imported.name, "架构顾问")
        XCTAssertEqual(imported.preferredMode, .council)
        XCTAssertTrue(imported.pinnedToSidebar)
        XCTAssertEqual(imported.formFields.count, 1)
        XCTAssertNil(imported.providerID)
        XCTAssertNil(imported.panelProviderIDs)
        XCTAssertNil(imported.chairProviderID)
        XCTAssertNil(imported.mcpServerIDs)
        XCTAssertTrue(imported.skillIDs.isEmpty)
        XCTAssertNil(imported.knowledgeFolderID)

        // 非法 JSON 抛错
        XCTAssertThrowsError(try Persona.importKownBotJSON(Data("{bad".utf8)))
    }

    // MARK: - 4. ExportSanitizer SafeShare 脱敏安检阀

    func testExportSanitizerProtectsMarkdownHTMLJSONAndGitHubPages() throws {
        let pid = UUID().uuidString
        let turn = Turn(
            prompt: "请给张三（手机 13900139000，邮箱 zhangsan@example.com）发一封邮件，密钥是 sk-ant-api03-supersecretkey999。",
            systemPrompt: "",
            responses: [pid: "好的，已草拟发送给 zhangsan@example.com 与 13900139000 的内容。"],
            providerSnapshot: [pid: ProviderConfig(displayName: "GPT-4o", kind: .openAICompatible)],
            panelOrder: [pid]
        )
        let conv = Conversation(title: "客户跟进", mode: .direct, turns: [turn])

        // Markdown 导出默认脱敏
        let mdResult = ConversationExporter.exportWithReport(for: conv, format: .markdown, sanitization: .safeDefault)
        XCTAssertTrue(mdResult.report.hasSensitiveContent)
        XCTAssertFalse(mdResult.text.contains("13900139000"))
        XCTAssertFalse(mdResult.text.contains("zhangsan@example.com"))
        XCTAssertFalse(mdResult.text.contains("sk-ant-api03-supersecretkey999"))
        XCTAssertTrue(mdResult.text.contains("[电话1]"))
        XCTAssertTrue(mdResult.text.contains("[邮箱1]"))
        XCTAssertTrue(mdResult.text.contains("[密钥1]"))
        XCTAssertGreaterThanOrEqual(mdResult.report.countsByCategory["电话"] ?? 0, 2)
        XCTAssertGreaterThanOrEqual(mdResult.report.countsByCategory["邮箱"] ?? 0, 2)
        XCTAssertEqual(mdResult.report.countsByCategory["密钥"], 1)

        // HTML 导出默认脱敏并附带 SafeShare 页脚说明
        let htmlResult = HTMLExporter.htmlWithReport(for: conv, sanitization: .safeDefault)
        XCTAssertFalse(htmlResult.text.contains("13900139000"))
        XCTAssertFalse(htmlResult.text.contains("zhangsan@example.com"))
        XCTAssertTrue(htmlResult.text.contains("SafeShare 已自动脱敏"))

        // JSON 导出默认脱敏
        let jsonData = try ConversationExporter.json(for: conv, sanitization: .safeDefault)
        let jsonStr = try XCTUnwrap(String(data: jsonData, encoding: .utf8))
        XCTAssertFalse(jsonStr.contains("13900139000"))
        XCTAssertFalse(jsonStr.contains("zhangsan@example.com"))

        // GitHub Pages 发布前安检阀拦截敏感信息
        let rawArtifactHTML = "<html><body><p>联系人：13900139000，邮箱 dev@example.org</p></body></html>"
        let prepared = GitHubPagesPublisher.prepareHTMLForPublish(rawArtifactHTML, sanitization: .safeDefault)
        XCTAssertTrue(prepared.report.hasSensitiveContent)
        XCTAssertFalse(prepared.text.contains("13900139000"))
        XCTAssertFalse(prepared.text.contains("dev@example.org"))
        XCTAssertTrue(prepared.text.contains("[电话1]"))
        XCTAssertTrue(prepared.text.contains("[邮箱1]"))

        // 显式关闭脱敏时输出原文
        let rawMD = ConversationExporter.markdown(for: conv, sanitization: .disabled)
        XCTAssertTrue(rawMD.contains("13900139000"))
        XCTAssertTrue(rawMD.contains("zhangsan@example.com"))
    }

    // MARK: - 5. 互动多模型对战单文件 HTML 盲测与对阵图

    func testInteractiveBattleHTMLIncludesBlindModeScoresAndTournamentBracket() {
        let pA = UUID().uuidString
        let pB = UUID().uuidString
        let cfgA = ProviderConfig(displayName: "Claude Sonnet", kind: .anthropic, model: "claude-sonnet-4-6")
        let cfgB = ProviderConfig(displayName: "GPT-4o", kind: .openAICompatible, model: "gpt-4o")

        let votes = CouncilVote(
            scores: [
                pA: .init(accuracy: 9, completeness: 9, actionability: 8, clarity: 9),
                pB: .init(accuracy: 8, completeness: 8, actionability: 9, clarity: 8)
            ],
            rationale: "两家都很稳健，Claude 结构更清晰。"
        )
        let bracket = [
            TournamentRound(
                index: 1,
                title: "决赛",
                matches: [
                    TournamentRound.Match(
                        aProviderID: pA,
                        bProviderID: pB,
                        winnerProviderID: pA,
                        rationale: "论证更严密"
                    )
                ]
            )
        ]

        let turn = Turn(
            prompt: "对比 SQLite 和 PostgreSQL，联系人 13800138000",
            systemPrompt: "",
            responses: [
                pA: "SQLite 零运维，PostgreSQL 并发强。",
                pB: "单机选 SQLite，多节点选 PostgreSQL。"
            ],
            chairProviderID: pA,
            chairSummary: "中小型本地应用优先 SQLite。",
            providerSnapshot: [pA: cfgA, pB: cfgB],
            panelOrder: [pA, pB],
            tournamentRounds: bracket,
            councilVotes: votes
        )
        let conv = Conversation(title: "数据库擂台赛", mode: .tournament, turns: [turn])

        let result = InteractiveBattleHTMLExporter.export(
            conversation: conv,
            options: InteractiveBattleExportOptions(startInBlindMode: true, sanitization: .safeDefault)
        )

        XCTAssertEqual(result.modelCount, 2)
        XCTAssertEqual(result.turnCount, 1)
        // 默认开启盲测模式 + 匿名代号 + 投票与揭晓交互
        XCTAssertTrue(result.html.contains("class=\"blind-active\""))
        XCTAssertTrue(result.html.contains("模型 A"))
        XCTAssertTrue(result.html.contains("模型 B"))
        XCTAssertTrue(result.html.contains("data-real=\"Claude Sonnet\""))
        XCTAssertTrue(result.html.contains("data-real=\"GPT-4o\""))
        XCTAssertTrue(result.html.contains("揭晓模型身份"))
        XCTAssertTrue(result.html.contains("投它一票"))
        // 分栏 / 标签切换
        XCTAssertTrue(result.html.contains("data-layout=\"split\""))
        XCTAssertTrue(result.html.contains("data-layout=\"tabs\""))
        // 四维评分条 + 淘汰赛对阵图
        XCTAssertTrue(result.html.contains("四维评分榜"))
        XCTAssertTrue(result.html.contains("35 / 40"))
        XCTAssertTrue(result.html.contains("淘汰赛对阵图"))
        XCTAssertTrue(result.html.contains("最终冠军"))
        // 零外部 CDN，且 SafeShare 脱敏了手机号
        XCTAssertFalse(result.html.contains("https://cdn."))
        XCTAssertFalse(result.html.contains("13800138000"))
        XCTAssertTrue(result.sanitizationReport.hasSensitiveContent)
    }

    // MARK: - 6. Markdown / Structured JSON 表格转 UTF-8 BOM CSV & TSV

    func testTableDataExporterParsesMarkdownAndJSONToUTF8BOMCSVAndTSV() throws {
        let mdText = """
        下面是一段带代码块的说明：
        ```
        | 假表头 | 假列 |
        |---|---|
        | 不应被解析 | 跳过 |
        ```

        | 方案 | 延迟(ms) | 备注 |
        |---|:---:|---|
        | SQLite | 1.2 | 本地直连, 零运维 |
        | Redis | 0.8 | 内存"极速" \\| 需部署 |
        """

        let mdTables = TableDataExporter.extractMarkdownTables(from: mdText)
        XCTAssertEqual(mdTables.count, 1)
        let table = try XCTUnwrap(mdTables.first)
        XCTAssertEqual(table.headers, ["方案", "延迟(ms)", "备注"])
        XCTAssertEqual(table.rows.count, 2)
        XCTAssertEqual(table.rows[0], ["SQLite", "1.2", "本地直连, 零运维"])
        XCTAssertEqual(table.rows[1], ["Redis", "0.8", "内存\"极速\" | 需部署"])

        // UTF-8 BOM CSV 校验（EF BB BF 开头 + RFC 4180 转义逗号与双引号）
        let csvData = TableDataExporter.csvData(from: table, includeUTF8BOM: true)
        XCTAssertGreaterThanOrEqual(csvData.count, 3)
        XCTAssertEqual(Array(csvData.prefix(3)), [0xEF, 0xBB, 0xBF])

        let csvString = TableDataExporter.csv(from: table, includeUTF8BOM: true)
        XCTAssertTrue(csvString.hasPrefix(TableDataExporter.utf8BOM))
        XCTAssertTrue(csvString.contains("\"本地直连, 零运维\""))
        XCTAssertTrue(csvString.contains("\"内存\"\"极速\"\" | 需部署\""))

        // TSV 校验
        let tsv = TableDataExporter.tsv(from: table)
        let tsvLines = tsv.components(separatedBy: "\n")
        XCTAssertEqual(tsvLines.count, 3)
        XCTAssertEqual(tsvLines[0], "方案\t延迟(ms)\t备注")
        XCTAssertEqual(tsvLines[1], "SQLite\t1.2\t本地直连, 零运维")

        // Structured JSON 提取（支持 ```json 包裹的对象数组与根对象嵌套数组）
        let structuredJSON = """
        ```json
        {
          "candidates": [
            {"model": "Claude", "score": 9.5, "tags": ["准确", "清晰"]},
            {"model": "GPT-4o", "score": 9.2, "tags": ["全面"]}
          ]
        }
        ```
        """
        let jsonTables = TableDataExporter.extractJSONTables(from: structuredJSON)
        XCTAssertEqual(jsonTables.count, 1)
        let jTable = try XCTUnwrap(jsonTables.first)
        XCTAssertEqual(jTable.sourceKind, .structuredJSON)
        XCTAssertEqual(jTable.headers, ["model", "score", "tags"])
        XCTAssertEqual(jTable.rows.count, 2)
        XCTAssertEqual(jTable.rows[0], ["Claude", "9.5", "准确; 清晰"])

        // ConversationExporter 端到端导出 CSV / TSV 且执行 SafeShare 脱敏
        let pid = UUID().uuidString
        let turn = Turn(
            prompt: "输出联系人表",
            systemPrompt: "",
            responses: [pid: "| 角色 | 联系邮箱 |\n|---|---|\n| 负责人 | owner@example.com |"],
            providerSnapshot: [pid: ProviderConfig(displayName: "Gemini", kind: .gemini)],
            panelOrder: [pid]
        )
        let conv = Conversation(title: "通讯录对比", mode: .structured, turns: [turn])
        let (exportedCSVData, report) = ConversationExporter.csvData(for: conv, sanitization: .safeDefault)
        XCTAssertEqual(Array(exportedCSVData.prefix(3)), [0xEF, 0xBB, 0xBF])
        let exportedCSV = try XCTUnwrap(String(data: exportedCSVData, encoding: .utf8))
        XCTAssertTrue(report.hasSensitiveContent)
        XCTAssertFalse(exportedCSV.contains("owner@example.com"))
        XCTAssertTrue(exportedCSV.contains("[邮箱1]"))

        let exportedTSV = ConversationExporter.tsv(for: conv, sanitization: .safeDefault)
        XCTAssertTrue(exportedTSV.contains("角色\t联系邮箱"))
        XCTAssertFalse(exportedTSV.contains("owner@example.com"))
    }
}
