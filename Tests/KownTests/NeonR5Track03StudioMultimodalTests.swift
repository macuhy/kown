import Foundation
import PDFKit
import XCTest
@testable import Kown

/// Neon 5×5 Track 03（Studio 画布、PDF 精读检索、多模态音视频/播客字幕同步与知识图谱生产力闭环）全套单测。
final class NeonR5Track03StudioMultimodalTests: XCTestCase {

    // MARK: - Round 1: PDF 全文检索、目录大纲与大页数缓存策略

    func testPDFCachePolicyEvictsOldestByPageBudgetWhilePreservingActive() {
        let active = URL(fileURLWithPath: "/tmp/active.pdf")
        let old1 = URL(fileURLWithPath: "/tmp/old1.pdf")
        let old2 = URL(fileURLWithPath: "/tmp/old2.pdf")
        let old3 = URL(fileURLWithPath: "/tmp/old3.pdf")

        // 总页数 200 + 150 + 120 + 80 = 550 > 400，应淘汰最老的 old3(80) 与 old2(120)，剩余 350 <= 400
        let victims = DuoPDFCachePolicy.urlsToEvict(
            order: [active, old1, old2, old3],
            pageCounts: [active: 200, old1: 150, old2: 120, old3: 80],
            activeURL: active,
            maxDocuments: 6,
            maxTotalPages: 400
        )
        XCTAssertEqual(victims, [old3, old2])
        XCTAssertFalse(victims.contains(active))

        // 单份超大活跃文档（500 页）不得被淘汰
        let single = DuoPDFCachePolicy.urlsToEvict(
            order: [active],
            pageCounts: [active: 500],
            activeURL: active,
            maxDocuments: 6,
            maxTotalPages: 400
        )
        XCTAssertTrue(single.isEmpty)
    }

    func testPDFSearchEngineWrapAroundNavigationAndSnippetBuilder() {
        XCTAssertNil(DuoPDFSearchEngine.nextIndex(current: nil, total: 0, step: 1))
        XCTAssertEqual(DuoPDFSearchEngine.nextIndex(current: nil, total: 5, step: 1), 0)
        XCTAssertEqual(DuoPDFSearchEngine.nextIndex(current: nil, total: 5, step: -1), 4)
        XCTAssertEqual(DuoPDFSearchEngine.nextIndex(current: 4, total: 5, step: 1), 0)
        XCTAssertEqual(DuoPDFSearchEngine.nextIndex(current: 0, total: 5, step: -1), 4)

        let pageText = "第一章 架构设计\n本系统采用双栏折痕工作台设计，支持离线 PDF 精读检索与实时高亮跳转，保障大文档稳定缩放。"
        let snippet = DuoPDFSearchEngine.buildSnippet(pageText: pageText, matchText: "精读检索", maxLength: 36)
        XCTAssertTrue(snippet.contains("精读检索"))
        XCTAssertFalse(snippet.contains("\n"))
    }

    func testPDFOutlineExtractorFlattensNestedOutlineTreeWithOneBasedPages() {
        let doc = PDFDocument()
        let p1 = PDFPage()
        let p2 = PDFPage()
        let p3 = PDFPage()
        doc.insert(p1, at: 0)
        doc.insert(p2, at: 1)
        doc.insert(p3, at: 2)

        let root = PDFOutline()
        let ch1 = PDFOutline()
        ch1.label = "引言"
        ch1.destination = PDFDestination(page: p1, at: CGPoint(x: 0, y: 500))

        let sec11 = PDFOutline()
        sec11.label = "1.1 背景"
        sec11.destination = PDFDestination(page: p2, at: CGPoint(x: 0, y: 400))
        ch1.insertChild(sec11, at: 0)

        let ch2 = PDFOutline()
        ch2.label = "结论"
        ch2.destination = PDFDestination(page: p3, at: CGPoint(x: 0, y: 300))

        root.insertChild(ch1, at: 0)
        root.insertChild(ch2, at: 1)
        doc.outlineRoot = root

        let items = DuoPDFOutlineExtractor.extract(from: doc)
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items[0].title, "引言")
        XCTAssertEqual(items[0].pageNumber, 1)
        XCTAssertEqual(items[0].depth, 0)
        XCTAssertEqual(items[1].title, "1.1 背景")
        XCTAssertEqual(items[1].pageNumber, 2)
        XCTAssertEqual(items[1].depth, 1)
        XCTAssertEqual(items[2].title, "结论")
        XCTAssertEqual(items[2].pageNumber, 3)
        XCTAssertEqual(items[2].depth, 0)
    }

    // MARK: - Round 2: 画布 JS/Mermaid 运行时错误捕获自愈 + CSV & 图表升级

    func testArtifactRuntimeErrorBridgeParsesClearAndErrorAndBuildsSelfHealPrompts() {
        let clear = ArtifactRuntimeErrorBridge.parse(body: ["kind": "clear"])
        XCTAssertTrue(clear.isClear)
        XCTAssertNil(clear.error)

        let parsed = ArtifactRuntimeErrorBridge.parse(body: [
            "kind": "error",
            "message": "ReferenceError: chartData is not defined",
            "source": "window.onerror",
            "line": 42,
            "column": 12
        ])
        XCTAssertFalse(parsed.isClear)
        let err = try! XCTUnwrap(parsed.error)
        XCTAssertEqual(err.source, "window.onerror")
        XCTAssertEqual(err.line, 42)
        XCTAssertEqual(err.column, 12)
        XCTAssertTrue(err.conciseSummary.contains("第 42 行第 12 列"))

        let htmlPrompt = ArtifactRuntimeErrorBridge.buildSelfHealInstruction(error: err, kind: .html)
        XCTAssertTrue(htmlPrompt.contains("HTML/JavaScript"))
        XCTAssertTrue(htmlPrompt.contains("ReferenceError: chartData is not defined"))

        let mermaidPrompt = ArtifactRuntimeErrorBridge.buildSelfHealInstruction(error: err, kind: .mermaid)
        XCTAssertTrue(mermaidPrompt.contains("Mermaid"))

        let toolPrompt = ArtifactRuntimeErrorBridge.buildToolSelfHealInstruction(error: err)
        XCTAssertTrue(toolPrompt.contains("交互工具"))
    }

    func testMermaidShellIncludesRuntimeErrorReportingHook() {
        let shell = ArtifactHTMLBuilder.mermaidShellDocument(scriptBody: "window.mermaid = {};", dark: true)
        XCTAssertTrue(shell.contains("__kownReportRuntimeError"))
        XCTAssertTrue(shell.contains("__kownClearRuntimeError"))
    }

    func testCSVNumericParserHandlesCurrencyMagnitudeSuffixesAndRejectsMalformedCommas() {
        let yen = InteractiveCSVTableModel.parseNumericCell("¥1,234.50")
        XCTAssertEqual(yen?.value ?? 0, 1234.5, accuracy: 1e-6)
        XCTAssertEqual(yen?.currencyPrefix, "¥")

        let wan = InteractiveCSVTableModel.parseNumericCell("2.5万")
        XCTAssertEqual(wan?.value ?? 0, 25_000, accuracy: 1e-6)

        let kilo = InteractiveCSVTableModel.parseNumericCell("$3.2k")
        XCTAssertEqual(kilo?.value ?? 0, 3200, accuracy: 1e-6)

        let negParen = InteractiveCSVTableModel.parseNumericCell("($1,200)")
        XCTAssertEqual(negParen?.value ?? 0, -1200, accuracy: 1e-6)

        // 非法千分位与日期不应被误判为数字
        XCTAssertNil(InteractiveCSVTableModel.parseNumericCell("1,2,3"))
        XCTAssertNil(InteractiveCSVTableModel.parseNumericCell("2026-01-02"))
    }

    func testCSVColumnPredicatesMixedSortAndMedianStatistics() {
        let csv = """
        产品,区域,营收,增长率
        Alpha,华东,"¥1,200",12%
        Beta,华北,"¥3,500",25%
        Gamma,华东,N/A,-
        Delta,华东,"¥2,000",18%
        """
        guard let model = InteractiveCSVTableModel.parse(csv) else {
            return XCTFail("Failed to parse CSV")
        }

        // 列限定 + 数值比较过滤
        let filtered = model.filteredRows(query: "区域:华东 营收>=1500")
        XCTAssertEqual(filtered.count, 1)
        XCTAssertEqual(filtered[0][0], "Delta")

        // 混排排序：数值项应统一置于非数值占位符("N/A")之前，按数值升序
        let sortedAsc = model.processedRows(query: "", sort: .init(columnIndex: 2, direction: .ascending))
        XCTAssertEqual(sortedAsc.map { $0[0] }, ["Alpha", "Delta", "Beta", "Gamma"])

        // 中位数：1200, 2000, 3500 -> median = 2000
        let stats = model.columnStats()
        XCTAssertEqual(stats[2].median, 2000, accuracy: 1e-6)
        XCTAssertEqual(stats[2].sum, 6700, accuracy: 1e-6)
    }

    func testInteractiveChartSpecParsesCurrencyAndParenthesizedNegatives() {
        let json = """
        {
          "type": "bar",
          "title": "季度利润",
          "data": [
            {"label": "Q1", "value": "$1,200"},
            {"label": "Q2", "value": "($300)"},
            {"label": "Q3", "value": "2.5k"}
          ]
        }
        """
        guard let spec = InteractiveChartSpec.parse(json) else {
            return XCTFail("Expected valid chart spec")
        }
        XCTAssertEqual(spec.points.count, 3)
        XCTAssertEqual(spec.points[0].value, 1200, accuracy: 1e-6)
        XCTAssertEqual(spec.points[1].value, -300, accuracy: 1e-6)
        XCTAssertEqual(spec.points[2].value, 2500, accuracy: 1e-6)
    }

    // MARK: - Round 3: 实时语音退避重连、权限引导与同传导出/常用短语

    func testRealtimeReconnectPolicyBackoffAndRetryableCloseCodes() {
        XCTAssertEqual(RealtimeReconnectPolicy.delaySeconds(forAttempt: 1), 1.0)
        XCTAssertEqual(RealtimeReconnectPolicy.delaySeconds(forAttempt: 2), 2.5)
        XCTAssertEqual(RealtimeReconnectPolicy.delaySeconds(forAttempt: 3), 5.0)
        XCTAssertNil(RealtimeReconnectPolicy.delaySeconds(forAttempt: 0))
        XCTAssertNil(RealtimeReconnectPolicy.delaySeconds(forAttempt: 4))

        XCTAssertTrue(RealtimeReconnectPolicy.isRetryableCloseCode(1006))
        XCTAssertTrue(RealtimeReconnectPolicy.isRetryableCloseCode(1011))
        XCTAssertFalse(RealtimeReconnectPolicy.isRetryableCloseCode(1008))
        XCTAssertFalse(RealtimeReconnectPolicy.isRetryableCloseCode(4001))
    }

    func testVoicePermissionGuidanceDetectsMicrophoneSpeechAndCameraDenials() {
        XCTAssertEqual(
            VoicePermissionGuidance.detect(from: "麦克风权限被拒绝:请在系统设置中允许 Kown 使用麦克风。"),
            .microphone
        )
        XCTAssertEqual(
            VoicePermissionGuidance.detect(from: "Speech recognition permission denied"),
            .speechRecognition
        )
        XCTAssertEqual(
            VoicePermissionGuidance.detect(from: "无法开启摄像头权限，请在隐私设置开启"),
            .camera
        )
        XCTAssertNil(VoicePermissionGuidance.detect(from: "网络连接超时，请稍后重试"))
    }

    func testDuoInterpreterQuickPhrasesAndMarkdownTranscriptExporter() {
        XCTAssertGreaterThanOrEqual(DuoInterpreterQuickPhrase.presets.count, 5)
        let slower = DuoInterpreterQuickPhrase.presets[0]
        XCTAssertTrue(slower.text(for: .zhCN).contains("慢一点"))
        XCTAssertTrue(slower.text(for: .enUS).lowercased().contains("slower"))
        XCTAssertTrue(slower.text(for: .jaJP).contains("ゆっくり"))

        let turns = [
            InterpreterTurn(
                speaker: .selfSide,
                sourceLanguage: .zhCN,
                targetLanguage: .enUS,
                sourceText: "你好，请问登机口在哪里？",
                translatedText: "Hello, where is the boarding gate?"
            ),
            InterpreterTurn(
                speaker: .partnerSide,
                sourceLanguage: .enUS,
                targetLanguage: .zhCN,
                sourceText: "Gate B12 is straight ahead.",
                translatedText: "B12 登机口就在正前方。"
            )
        ]
        let md = DuoInterpreterTranscriptExporter.exportMarkdown(
            turns: turns,
            selfLanguage: .zhCN,
            partnerLanguage: .enUS
        )
        XCTAssertTrue(md.contains("# 双屏面对面同传纪要"))
        XCTAssertTrue(md.contains("总轮次**：2"))
        XCTAssertTrue(md.contains("Hello, where is the boarding gate?"))
        XCTAssertTrue(md.contains("B12 登机口就在正前方。"))
    }

    // MARK: - Round 4: 播客章节/台词进度同步、Markdown/SRT 导出、知识库与知识图谱检索

    func testPodcastActiveChapterLineProgressFilterAndMarkdownSRTExport() {
        let lines = [
            PodcastTimedLine(index: 0, speaker: .hostA, speakerName: "林哲", text: "欢迎收听本期 AI 架构简报。", chapterTitle: "开场", startTime: 0, endTime: 4),
            PodcastTimedLine(index: 1, speaker: .hostB, speakerName: "苏瑶", text: "今天我们重点拆解折痕双栏体验。", chapterTitle: "双栏拆解", startTime: 4.5, endTime: 9.5)
        ]
        let chapters = [
            PodcastChapter(title: "开场", startTime: 0, endTime: 4.5, startLineIndex: 0),
            PodcastChapter(title: "双栏拆解", startTime: 4.5, endTime: 9.5, startLineIndex: 1)
        ]
        let episode = PodcastEpisode(
            title: "Kown 架构深度解析",
            summary: "两分钟掌握双栏核心设计",
            audioFileName: "test.m4a",
            duration: 9.5,
            chapters: chapters,
            timedLines: lines
        )

        XCTAssertEqual(PodcastStudioService.activeChapterIndex(at: 2.0, in: chapters), 0)
        XCTAssertEqual(PodcastStudioService.activeChapterIndex(at: 6.0, in: chapters), 1)
        XCTAssertEqual(PodcastStudioService.lineProgress(at: 2.0, line: lines[0]), 0.5, accuracy: 1e-6)
        XCTAssertEqual(PodcastStudioService.lineProgress(at: 10.0, line: lines[0]), 1.0, accuracy: 1e-6)

        let filtered = PodcastStudioService.filterTimedLines(query: "苏瑶 双栏", in: lines)
        XCTAssertEqual(filtered.count, 1)
        XCTAssertEqual(filtered[0].index, 1)

        let md = PodcastStudioService.exportTranscriptMarkdown(for: episode)
        XCTAssertTrue(md.contains("# Kown 架构深度解析"))
        XCTAssertTrue(md.contains("## [0:04] 双栏拆解"))
        XCTAssertTrue(md.contains("苏瑶"))

        let srt = PodcastStudioService.exportSRT(for: episode)
        XCTAssertTrue(srt.contains("00:00:00,000 --> 00:00:04,000"))
        XCTAssertTrue(srt.contains("00:00:04,500 --> 00:00:09,500"))
        XCTAssertTrue(srt.contains("林哲：欢迎收听本期 AI 架构简报。"))
    }

    func testKnowledgeDocumentSearchEngineMatchesContentTagsAndBuildsSnippets() {
        let doc1 = KnowledgeDoc(
            name: "架构白皮书.md",
            text: "本文介绍了 Kown 的本地 RAG 向量检索与混合重排管线，能够在离线环境下实现毫秒级上下文注入。",
            frontmatterTags: ["RAG", "架构"]
        )
        let doc2 = KnowledgeDoc(
            name: "周会纪要.md",
            text: "下周计划完成 iOS 真机 Release 编译验证。",
            frontmatterTags: ["会议"]
        )
        let folder = KnowledgeFolder(name: "核心文档", docs: [doc1, doc2])

        let hits = KnowledgeDocumentSearchEngine.search(query: "RAG 离线", in: [folder])
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].docName, "架构白皮书.md")
        XCTAssertEqual(hits[0].folderName, "核心文档")
        XCTAssertGreaterThanOrEqual(hits[0].matchCount, 2)
        XCTAssertTrue(hits[0].snippet.contains("RAG") || hits[0].snippet.contains("离线"))
    }

    func testKnowledgeGraphSearchEnginePrioritizesTitleMatchesAndCyclesIndices() {
        let n1 = GraphNode(id: "k1", kind: .knowledge, title: "SwiftUI 栈深优化", subtitle: "知识", embedText: "防止 1MB 栈溢出", refID: nil)
        let n2 = GraphNode(id: "c1", kind: .conversation, title: "性能复盘", subtitle: "对话", embedText: "讨论了 SwiftUI 栈深与类型擦除", refID: nil)
        let n3 = GraphNode(id: "m1", kind: .memory, title: "个人偏好", subtitle: "记忆", embedText: "喜欢深色主题", refID: nil)
        let graph = KnowledgeGraph(
            nodes: [n2, n3, n1],
            edges: [GraphEdge(a: "k1", b: "c1", weight: 0.85)]
        )

        let matches = KnowledgeGraphSearchEngine.matchingNodes(query: "SwiftUI 栈深", in: graph)
        XCTAssertEqual(matches.map { $0.id }, ["k1", "c1"])
        XCTAssertEqual(KnowledgeGraphSearchEngine.nextMatchIndex(current: 0, total: 2, step: 1), 1)
        XCTAssertEqual(KnowledgeGraphSearchEngine.nextMatchIndex(current: 1, total: 2, step: 1), 0)
        XCTAssertEqual(KnowledgeGraphSearchEngine.nextMatchIndex(current: 0, total: 2, step: -1), 1)
    }

    // MARK: - Round 5: 会议行动项导出、批量重跑聚合、评测摘要导出与交付物分享

    func testMeetingActionChecklistExporterSupportsAllAndOpenOnlyModes() {
        let workflow = MeetingWorkflow(
            title: "Q2 发布评审",
            attendees: [],
            preMeeting: .init(objective: "", agenda: [], preparationItems: [], questionsToResolve: []),
            inMeeting: .init(
                summary: "确认 0.41 发布节奏",
                captureHints: [],
                decisions: [.init(text: "本周五冻结分支", owner: "Alice", evidence: nil)],
                risks: [],
                actionItems: [
                    .init(title: "补齐 iOS 栈深单测", owner: "Bob", dueText: "周五前", status: .open),
                    .init(title: "更新依赖版本", owner: "Carol", dueText: "周三", status: .done)
                ]
            ),
            postMeeting: .init(followUpDrafts: [], reminderSuggestions: [], trackingSummary: "")
        )

        XCTAssertEqual(MeetingActionChecklistExporter.openActionCount(in: workflow), 1)

        let allMD = MeetingActionChecklistExporter.exportMarkdownChecklist(workflow: workflow, onlyOpen: false)
        XCTAssertTrue(allMD.contains("- [ ] 补齐 iOS 栈深单测 （@Bob · 截止：周五前）"))
        XCTAssertTrue(allMD.contains("- [x] 更新依赖版本 （@Carol · 截止：周三）"))
        XCTAssertTrue(allMD.contains("本周五冻结分支"))

        let openMD = MeetingActionChecklistExporter.exportMarkdownChecklist(workflow: workflow, onlyOpen: true)
        XCTAssertTrue(openMD.contains("补齐 iOS 栈深单测"))
        XCTAssertFalse(openMD.contains("更新依赖版本"))
    }

    @MainActor
    func testBatchResultSummaryHelperSummarizesAndExtractsFailedPrompts() {
        let pid = UUID()
        let c0 = BatchRunner.Cell(promptIndex: 0, providerIndex: 0, providerID: pid)
        c0.status = .done
        let c1 = BatchRunner.Cell(promptIndex: 1, providerIndex: 0, providerID: pid)
        c1.status = .failed
        let c2 = BatchRunner.Cell(promptIndex: 2, providerIndex: 0, providerID: pid)
        c2.status = .pending

        let summary = BatchResultSummaryHelper.summarize(cells: [c0, c1, c2])
        XCTAssertEqual(summary.total, 3)
        XCTAssertEqual(summary.succeeded, 1)
        XCTAssertEqual(summary.failed, 1)
        XCTAssertEqual(summary.pending, 1)
        XCTAssertEqual(summary.successRate, 0.5, accuracy: 1e-6)

        let failedText = BatchResultSummaryHelper.failedPromptsText(
            prompts: ["题A", "题B", "题C"],
            cells: [c0, c1, c2]
        )
        XCTAssertEqual(failedText, "题B")
    }

    func testEvalSummaryMarkdownExporterAndDeliverableExecutiveSummaryHelper() {
        let md = EvalSummaryMarkdownExporter.export(
            suiteName: "代码能力回归集",
            caseCount: 10,
            columns: [
                .init(title: "Gemini | v1", pass: 9, judged: 10, averageRubricScore: 9.2, averageElapsed: 1.4, totalTokens: 4200, totalCostUSD: 0.0125)
            ]
        )
        XCTAssertTrue(md.contains("# 评测摘要：代码能力回归集（共 10 题）"))
        XCTAssertTrue(md.contains("9/10 (90%)"))
        XCTAssertTrue(md.contains("9.2/10"))
        XCTAssertTrue(md.contains("$0.0125"))
        XCTAssertTrue(md.contains("Gemini \\| v1"))

        let req = DeliverableRequest(
            title: "季度技术复盘",
            sourceKind: .meeting,
            targetKind: .webpage,
            sourceText: "正文内容",
            audience: "研发团队",
            goal: "对齐架构路线"
        )
        let deliv = DeliverableStudioService.generate(req)
        let share = DeliverableExecutiveSummaryHelper.buildQuickShareText(deliverable: deliv, request: req, maxBodyChars: 40)
        XCTAssertTrue(share.contains("受众：研发团队"))
        XCTAssertTrue(share.contains("目标：对齐架构路线"))
    }

    // MARK: - 栈深与静态规范护栏自检（覆盖全部 Track 03 修改视图）

    func testAllTrack03ModifiedViewsMaintainShallowModifierChainsAndZeroBundleModule() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let modifiedRelativePaths = [
            "Sources/Kown/Views/PDFWorkbenchView.swift",
            "Sources/Kown/Views/DuoWorkbenchHostView.swift",
            "Sources/Kown/Views/ArtifactPreviewView.swift",
            "Sources/Kown/Views/GenerativeToolView.swift",
            "Sources/Kown/Views/InteractiveCSVTableView.swift",
            "Sources/Kown/Views/InteractiveChartArtifactView.swift",
            "Sources/Kown/Views/RealtimeVoiceView.swift",
            "Sources/Kown/Views/VoiceConversationView.swift",
            "Sources/Kown/Views/DuoInterpreterView.swift",
            "Sources/Kown/Services/PodcastStudioService.swift",
            "Sources/Kown/Views/PodcastPlayerBarView.swift",
            "Sources/Kown/Views/KnowledgeView.swift",
            "Sources/Kown/Views/KnowledgeGraphView.swift",
            "Sources/Kown/Views/MeetingWorkflowView.swift",
            "Sources/Kown/Views/DeliverableStudioView.swift",
            "Sources/Kown/Views/BatchView.swift",
            "Sources/Kown/Views/EvalView.swift"
        ]

        for rel in modifiedRelativePaths {
            let url = repoRoot.appendingPathComponent(rel)
            let src = try String(contentsOf: url, encoding: .utf8)
            let stripped = SwiftUIStackDepthGuardTests.SwiftUIModifierChainScanner.stripAllComments(from: src)
            XCTAssertFalse(stripped.contains("Bundle.module"), "\(rel) 不得包含 Bundle.module")
            if rel.hasPrefix("Sources/Kown/Views/") {
                let report = SwiftUIStackDepthGuardTests.SwiftUIModifierChainScanner.scan(source: src, relativePath: rel)
                XCTAssertLessThanOrEqual(
                    report.maxPresentationChain?.presentationModifiers.count ?? 0,
                    2,
                    "\(rel) 单段连续弹窗修饰符超过 2 个"
                )
            }
        }
    }
}
