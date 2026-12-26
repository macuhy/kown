import XCTest
@testable import Kown

final class Wave2InteractiveDataCanvasTests: XCTestCase {

    // MARK: - 1. Chart / ECharts 多方言容错解析与高清 PNG 导出

    func testEChartsOptionMultiSeriesBarAndAreaPromotion() {
        let echartsJSON = """
        const option = {
          // 季度营收与毛利
          title: { text: "2026 季度业绩", subtext: "单位：万元" },
          xAxis: { type: "category", name: "季度", data: ["Q1", "Q2", "Q3", "Q4"] },
          yAxis: { type: "value", name: "金额" },
          series: [
            { name: "营收", type: "line", areaStyle: {}, data: [120, 180, 210, 260], },
            { name: "利润", type: "line", data: [40, 62, 78, 95], },
          ],
        };
        """
        let spec = InteractiveChartSpec.parse(echartsJSON)
        XCTAssertNotNil(spec)
        XCTAssertEqual(spec?.title, "2026 季度业绩")
        XCTAssertEqual(spec?.subtitle, "单位：万元")
        XCTAssertEqual(spec?.xAxisLabel, "季度")
        XCTAssertEqual(spec?.yAxisLabel, "金额")
        XCTAssertEqual(spec?.chartKind, .area, "line + areaStyle should automatically promote to .area")
        XCTAssertEqual(spec?.seriesNames, ["营收", "利润"])
        XCTAssertEqual(spec?.points.count, 8)
        XCTAssertEqual(spec?.points(forLabel: "Q4").map(\.value), [260, 95])
    }

    func testEChartsPieAndScatterCoordinateTuples() {
        let pieJSON = """
        {
          "title": {"text": "渠道占比"},
          "series": [{
            "type": "pie",
            "data": [
              {"name": "自然流量", "value": 420},
              {"name": "广告投放", "value": 280},
              {"name": "合作伙伴", "value": 150}
            ]
          }]
        }
        """
        let pie = InteractiveChartSpec.parse(pieJSON)
        XCTAssertEqual(pie?.chartKind, .pie)
        XCTAssertEqual(pie?.points.count, 3)
        XCTAssertEqual(pie?.totalValue, 850)

        let scatterJSON = """
        {
          "type": "scatter",
          "title": "延迟与吞吐",
          "series": [{
            "name": "Model A",
            "type": "scatter",
            "data": [[10.5, 80.0, 12], [20.0, 120.5, 24], [35.0, 150.0, 30]]
          }]
        }
        """
        let scatter = InteractiveChartSpec.parse(scatterJSON)
        XCTAssertEqual(scatter?.chartKind, .scatter)
        XCTAssertTrue(scatter?.hasNumericXAxis == true)
        XCTAssertEqual(scatter?.points.count, 3)
        XCTAssertEqual(scatter?.points[1].xNumeric, 20.0)
        XCTAssertEqual(scatter?.points[1].value, 120.5)
        XCTAssertEqual(scatter?.points[1].size, 24)

        let nearest = scatter?.nearestPoint(x: 19.2, y: 118.0)
        XCTAssertEqual(nearest?.xNumeric, 20.0)
        XCTAssertEqual(nearest?.value, 120.5)
    }

    func testChartJSDialectAndEChartsDatasetAndDirtyJSONComments() {
        let chartJS = """
        {
          /* Chart.js 格式 */
          "type": "bar",
          "options": { "plugins": { "title": { "text": "城市销量 https://example.com" } } },
          "data": {
            "labels": ["北京", "上海", "深圳"],
            "datasets": [
              { "label": "2025", "data": [100, 140, 125] },
              { "label": "2026", "data": [130, 175, 160], }
            ]
          },
        }
        """
        let spec = InteractiveChartSpec.parse(chartJS)
        XCTAssertEqual(spec?.title, "城市销量 https://example.com", "URL inside string literal must not be stripped as comment")
        XCTAssertEqual(spec?.chartKind, .bar)
        XCTAssertEqual(spec?.seriesNames, ["2025", "2026"])
        XCTAssertEqual(spec?.points.count, 6)

        let datasetJSON = """
        {
          "title": "品类对比",
          "dataset": {
            "source": [
              ["Product", "2025", "2026"],
              ["Mac", 43.3, 85.8],
              ["iPad", 83.1, 73.4]
            ]
          },
          "series": [{"type": "bar"}, {"type": "bar"}]
        }
        """
        let datasetSpec = InteractiveChartSpec.parse(datasetJSON)
        XCTAssertEqual(datasetSpec?.chartKind, .bar)
        XCTAssertEqual(datasetSpec?.points.count, 4)
        XCTAssertEqual(datasetSpec?.seriesNames, ["2025", "2026"])

        // 普通非图表 JSON 不应误判为 chart
        XCTAssertFalse(InteractiveChartSpec.looksLikeChartJSON(#"{"name":"kown","version":2,"enabled":true}"#))
        XCTAssertTrue(InteractiveChartSpec.looksLikeChartJSON(chartJS))
    }

    func testLegacyChartJSONSpecRoundTrip() {
        let raw = #"{"type":"line","title":"DAU","labels":["Mon","Tue","Wed"],"values":[100,150,180]}"#
        guard let legacy = ChartJSONSpec.parse(raw) else {
            return XCTFail("Expected legacy ChartJSONSpec to parse")
        }
        let modern = InteractiveChartSpec(from: legacy)
        XCTAssertEqual(modern.title, "DAU")
        XCTAssertEqual(modern.chartKind, .line)
        XCTAssertEqual(modern.points.map(\.value), [100, 150, 180])
        let back = modern.toLegacyChartJSONSpec()
        XCTAssertEqual(back.chartType, .line)
        XCTAssertEqual(back.points.count, 3)
    }

    @MainActor
    func testInteractiveChartExporterRendersValidHighDPIPNG() {
        let spec = InteractiveChartSpec(
            title: "季度营收",
            chartKind: .bar,
            points: [
                .init(id: 0, label: "Q1", value: 120),
                .init(id: 1, label: "Q2", value: 185),
                .init(id: 2, label: "Q3", value: 240)
            ]
        )
        let pngData = InteractiveChartExporter.renderPNGData(for: spec, width: 480, height: 300, scale: 2.0, darkMode: false)
        XCTAssertNotNil(pngData)
        if let pngData {
            XCTAssertGreaterThan(pngData.count, 256)
            // 验证 PNG 魔数头: 89 50 4E 47 0D 0A 1A 0A
            let header = [UInt8](pngData.prefix(8))
            XCTAssertEqual(header, [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        }
    }

    // MARK: - 2. CSV / TSV 引号转义解析、排序、过滤、统计与 UTF-8 BOM 导出

    func testCSVRFC4180QuotedEscapesNewlinesAndBOM() {
        let csv = "\u{FEFF}" + #"""
        Product,Notes,Revenue,Margin
        "Widget, ""Pro""","Line 1
        Line 2","$1,250.50",42.5%
        "Gadget",Standard,"$800.00",37.5%
        "Basic","Empty price",,20.0%
        """#

        guard let table = InteractiveCSVTableModel.parse(csv) else {
            return XCTFail("Expected RFC-4180 CSV to parse")
        }
        XCTAssertEqual(table.headers, ["Product", "Notes", "Revenue", "Margin"])
        XCTAssertEqual(table.rowCount, 3)
        XCTAssertEqual(table.rows[0][0], #"Widget, "Pro""#)
        XCTAssertEqual(table.rows[0][1], "Line 1\nLine 2")
        XCTAssertEqual(table.rows[0][2], "$1,250.50")

        // 导出带 UTF-8 BOM 的 CSV 并无损回读
        let bomData = table.exportCSVData(includeBOM: true)
        XCTAssertEqual([UInt8](bomData.prefix(3)), [0xEF, 0xBB, 0xBF], "Exported CSV must start with UTF-8 BOM")
        let exportedString = String(decoding: bomData, as: UTF8.self)
        let reparsed = InteractiveCSVTableModel.parse(exportedString)
        XCTAssertEqual(reparsed?.headers, table.headers)
        XCTAssertEqual(reparsed?.rows, table.rows)
    }

    func testCSVFilteringSortingAndNumericAggregation() {
        let tsv = """
        City\tCategory\tOrders\tAmount
        Shanghai\tTech\t12\t¥1,200.00
        Beijing\tRetail\t5\t¥450.50
        Shanghai\tRetail\t20\t¥2,000.00
        Shenzhen\tTech\t8\t¥800.00
        """
        guard let table = InteractiveCSVTableModel.parse(tsv) else {
            return XCTFail("Expected TSV to parse")
        }
        XCTAssertEqual(table.detectedDelimiter, "\t")
        XCTAssertEqual(table.rowCount, 4)

        // 数值列降序排序（Orders 列：20, 12, 8, 5）
        let sortedDesc = table.processedRows(
            query: "",
            sort: .init(columnIndex: 2, direction: .descending)
        )
        XCTAssertEqual(sortedDesc.map { $0[2] }, ["20", "12", "8", "5"])

        // 货币数值升序排序（Amount 列：450.5, 800, 1200, 2000）
        let sortedAmountAsc = table.processedRows(
            query: "",
            sort: .init(columnIndex: 3, direction: .ascending)
        )
        XCTAssertEqual(sortedAmountAsc.map { $0[0] }, ["Beijing", "Shenzhen", "Shanghai", "Shanghai"])
        XCTAssertEqual(sortedAmountAsc.map { $0[3] }, ["¥450.50", "¥800.00", "¥1,200.00", "¥2,000.00"])

        // 多关键词实时过滤（空格 AND 语义）
        let filtered = table.processedRows(query: "shanghai retail", sort: nil)
        XCTAssertEqual(filtered.count, 1)
        XCTAssertEqual(filtered[0][2], "20")

        // 数值列自动识别与求和/均值统计
        let stats = table.columnStats()
        XCTAssertFalse(stats[0].isNumericColumn, "City is text")
        XCTAssertFalse(stats[1].isNumericColumn, "Category is text")
        XCTAssertTrue(stats[2].isNumericColumn, "Orders is numeric")
        XCTAssertEqual(stats[2].sum, 45, accuracy: 1e-6)
        XCTAssertEqual(stats[2].average, 11.25, accuracy: 1e-6)
        XCTAssertTrue(stats[3].isNumericColumn, "Amount is numeric currency")
        XCTAssertEqual(stats[3].currencyPrefix, "¥")
        XCTAssertEqual(stats[3].sum, 4450.5, accuracy: 1e-6)
        XCTAssertEqual(stats[3].average, 1112.625, accuracy: 1e-6)

        // 过滤后动态统计联动（仅上海 2 行）
        let shanghaiRows = table.filteredRows(query: "Shanghai")
        let shanghaiStats = table.columnStats(for: shanghaiRows)
        XCTAssertEqual(shanghaiStats[2].sum, 32, accuracy: 1e-6)
        XCTAssertEqual(shanghaiStats[3].sum, 3200, accuracy: 1e-6)
        XCTAssertEqual(shanghaiStats[3].average, 1600, accuracy: 1e-6)
    }

    // MARK: - 3. ArtifactExtractor 图表与 CSV 自动识别

    func testArtifactExtractorExtractsChartsAndCSVsWithoutBreakingLegacyExtract() {
        let markdown = """
        下面同时给出交互图表、数据表、HTML 卡片与普通配置 JSON：

        ```html
        <div>Hello Canvas</div>
        ```

        ```echarts
        {
          "title": {"text": "月活趋势"},
          "xAxis": {"data": ["1月", "2月", "3月"]},
          "series": [{"name": "MAU", "type": "line", "data": [10, 22, 35]}]
        }
        ```

        ```csv
        Name,Score
        Alice,95
        Bob,88
        ```

        ```json
        {"env": "prod", "debug": false}
        ```

        ```chart
        {"type":"bar","labels":["A","B"],"values":[5,9]}
        """

        // 既有 extract 路径保持 100% 兼容，仅抽 HTML/SVG/Mermaid
        let legacyBlocks = ArtifactExtractor.extract(markdown)
        XCTAssertEqual(legacyBlocks.count, 1)
        XCTAssertEqual(legacyBlocks[0].kind, .html)

        // 新数据产物抽取：自动提取 echarts + csv + 未闭合流式 chart，并忽略普通 json
        let dataBlocks = ArtifactExtractor.extractDataArtifacts(markdown)
        XCTAssertEqual(dataBlocks.count, 3)
        XCTAssertEqual(dataBlocks[0].kind, .chartJSON)
        XCTAssertEqual(dataBlocks[0].chartSpec?.title, "月活趋势")
        XCTAssertTrue(dataBlocks[0].isClosed)

        XCTAssertEqual(dataBlocks[1].kind, .csvTable)
        XCTAssertEqual(dataBlocks[1].csvTable?.rowCount, 2)
        XCTAssertTrue(dataBlocks[1].isClosed)

        XCTAssertEqual(dataBlocks[2].kind, .chartJSON)
        XCTAssertFalse(dataBlocks[2].isClosed, "Trailing unclosed streaming chart block should be flagged isClosed=false")
        XCTAssertEqual(dataBlocks[2].chartSpec?.points.count, 2)

        XCTAssertEqual(ArtifactExtractor.extractCharts(markdown).count, 2)
        XCTAssertEqual(ArtifactExtractor.extractCSVTables(markdown).count, 1)
    }

    // MARK: - 4. SessionDataSandboxBridge 物化、路径穿越防护与脚本引导头

    func testSandboxBridgeSanitizesTraversalPathsAndBlocksSymlinkEscape() throws {
        // 文件名净化校验
        XCTAssertEqual(SessionDataSandboxBridge.sanitizeFilename("../../etc/passwd"), "passwd")
        XCTAssertEqual(SessionDataSandboxBridge.sanitizeFilename(#"..\..\Windows\System32\data.csv"#), "data.csv")
        XCTAssertEqual(SessionDataSandboxBridge.sanitizeFilename("%2e%2e%2fsecret.json"), "secret.json")
        XCTAssertEqual(SessionDataSandboxBridge.sanitizeFilename(".../.env"), "env")
        XCTAssertEqual(SessionDataSandboxBridge.sanitizeFilename("../../../", fallbackIndex: 3), "input_3.txt")
        XCTAssertFalse(SessionDataSandboxBridge.sanitizeFilename("a/b\\c..d:e").contains("/"))
        XCTAssertFalse(SessionDataSandboxBridge.sanitizeFilename("a/b\\c..d:e").contains("\\"))
        XCTAssertFalse(SessionDataSandboxBridge.sanitizeFilename("a/b\\c..d:e").contains(".."))

        // Session ID 净化校验
        XCTAssertFalse(SessionDataSandboxBridge.sanitizeSessionID("../../escape/dir").contains(".."))
        XCTAssertFalse(SessionDataSandboxBridge.sanitizeSessionID("../../escape/dir").contains("/"))

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-sandbox-bridge-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let sessionID = "conv-wave2-01"
        let manifest = try SessionDataSandboxBridge.materialize(
            files: [
                .init(name: "../../evil/sales.csv", content: "Month,Revenue\nJan,100\nFeb,200"),
                .init(name: "sales.csv", content: "Month,Revenue\nMar,300\nApr,400"),
                .init(name: "config.json", content: #"{"currency":"CNY"}"#)
            ],
            sessionID: sessionID,
            baseDirectory: tempRoot
        )

        XCTAssertEqual(manifest.mountedFiles.count, 3)
        // 同名去重：sales.csv 与 sales_2.csv，且都严格落盘在 inputs/ 目录内
        XCTAssertEqual(manifest.mountedFiles.map(\.sanitizedName), ["sales.csv", "sales_2.csv", "config.json"])
        XCTAssertEqual(manifest.mountedFiles[0].relativePath, "./inputs/sales.csv")
        XCTAssertEqual(manifest.mountedFiles[0].previewColumns, ["Month", "Revenue"])
        XCTAssertEqual(manifest.mountedFiles[0].rowCount, 2)

        for mounted in manifest.mountedFiles {
            XCTAssertTrue(FileManager.default.fileExists(atPath: mounted.fileURL.path))
            XCTAssertTrue(mounted.fileURL.standardizedFileURL.path.hasPrefix(manifest.inputsDirectoryURL.standardizedFileURL.path + "/"))
        }

        // 正常读取成功
        let content = try SessionDataSandboxBridge.readMountedFile(
            named: "sales.csv",
            sessionID: sessionID,
            baseDirectory: tempRoot
        )
        XCTAssertTrue(content.contains("Jan,100"))

        // 显式路径穿越读取必须被拦截
        for evilName in ["../secret.txt", "../../etc/passwd", "%2e%2e%2fpasswd", "/etc/passwd", "sub/sales.csv", ".hidden"] {
            XCTAssertThrowsError(
                try SessionDataSandboxBridge.readMountedFile(named: evilName, sessionID: sessionID, baseDirectory: tempRoot)
            ) { error in
                guard case SessionDataSandboxBridge.BridgeError.pathTraversalBlocked = error else {
                    return XCTFail("Expected pathTraversalBlocked for \(evilName), got \(error)")
                }
            }
        }

        // 符号链接越狱防护：在 inputs/ 里放置指向外部文件的 symlink，读取时必须被拦截
        let outsideFile = tempRoot.appendingPathComponent("outside_secret.txt")
        try "TOP_SECRET".write(to: outsideFile, atomically: true, encoding: .utf8)
        let evilLink = manifest.inputsDirectoryURL.appendingPathComponent("leak.txt")
        try FileManager.default.createSymbolicLink(at: evilLink, withDestinationURL: outsideFile)
        XCTAssertThrowsError(
            try SessionDataSandboxBridge.readMountedFile(named: "leak.txt", sessionID: sessionID, baseDirectory: tempRoot)
        ) { error in
            guard case SessionDataSandboxBridge.BridgeError.pathTraversalBlocked = error else {
                return XCTFail("Expected symlink escape to be blocked, got \(error)")
            }
        }

        // Python / JS 引导头与上下文提示生成验证
        let pyPrelude = SessionDataSandboxBridge.generatePrelude(for: manifest, language: .python)
        XCTAssertTrue(pyPrelude.contains("KOWN_INPUTS"))
        XCTAssertTrue(pyPrelude.contains("./inputs/sales.csv"))
        XCTAssertTrue(pyPrelude.contains("def kown_load_csv"))
        XCTAssertTrue(pyPrelude.contains("def kown_emit_chart"))

        let jsPrelude = SessionDataSandboxBridge.generatePrelude(for: manifest, language: .javascript)
        XCTAssertTrue(jsPrelude.contains("KOWN_INPUTS"))
        XCTAssertTrue(jsPrelude.contains("function kownLoadJSON"))

        let llmPrompt = SessionDataSandboxBridge.buildLLMContextPrompt(for: manifest)
        XCTAssertTrue(llmPrompt.contains("./inputs/sales.csv"))
        XCTAssertTrue(llmPrompt.contains("Month, Revenue"))

        // 会话清理
        SessionDataSandboxBridge.cleanupSession(sessionID: sessionID, baseDirectory: tempRoot)
        XCTAssertFalse(FileManager.default.fileExists(atPath: manifest.workspaceURL.path))
    }

    #if os(macOS)
    func testSandboxBridgeEndToEndPythonAnalysisProducesChartAndCleanedCSV() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-e2e-sandbox-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let manifest = try SessionDataSandboxBridge.materialize(
            files: [
                .init(name: "raw_sales.csv", content: "Region,Q1,Q2\nEast,100,150\nWest,80,120\n")
            ],
            sessionID: "e2e-session",
            baseDirectory: tempRoot
        )

        let script = """
        rows = kown_load_csv("raw_sales.csv")
        cleaned = []
        points = []
        for r in rows:
            total = int(r["Q1"]) + int(r["Q2"])
            cleaned.append([r["Region"], total])
            points.append({"label": r["Region"], "value": total})
        kown_save_csv("cleaned_summary.csv", ["Region", "Total"], cleaned)
        kown_emit_chart({"type": "bar", "title": "区域汇总", "data": points})
        """

        let analysis = await SessionDataSandboxBridge.runAnalysis(
            code: script,
            language: .python,
            manifest: manifest
        )
        XCTAssertNil(analysis.runResult.failureReason)
        XCTAssertEqual(analysis.runResult.exitCode, 0, "stderr: \(analysis.runResult.stderr)")
        XCTAssertFalse(analysis.charts.isEmpty, "Expected InteractiveChartSpec parsed from Python analysis")
        XCTAssertEqual(analysis.charts.first?.title, "区域汇总")
        XCTAssertEqual(analysis.charts.first?.points.map(\.value), [250, 200])
        XCTAssertFalse(analysis.tables.isEmpty, "Expected cleaned CSV table collected from sandbox artifacts")
        XCTAssertEqual(analysis.tables.first?.headers, ["Region", "Total"])
        XCTAssertEqual(analysis.tables.first?.rows.first, ["East", "250"])
    }
    #endif

    // MARK: - 5. GenerativeToolView 外链导航安全锁、CSP 注入与数据沙箱桥接

    func testGenerativeToolNavigationGuardBlocksExternalLinksAndInjectsCSP() {
        // 放行初始本地文档加载与同页锚点
        XCTAssertTrue(GenerativeToolNavigationGuard.evaluate(url: URL(string: "about:blank"), isInitialLoad: true).isAllowed)
        XCTAssertTrue(GenerativeToolNavigationGuard.evaluate(url: nil, isInitialLoad: true).isAllowed)
        // 用 URLComponents 构造页内锚点，避免个别系统 URL(string:) 解析不出 # 时把用例误判成失败。
        var anchorParts = URLComponents()
        anchorParts.scheme = "about"
        anchorParts.path = "blank"
        anchorParts.fragment = "section-2"
        let anchorURL = anchorParts.url
        XCTAssertNotNil(anchorURL, "应能构造 about:blank 页内锚点")
        let anchorDecision = GenerativeToolNavigationGuard.evaluate(url: anchorURL, isInitialLoad: false)
        XCTAssertTrue(anchorDecision.isAllowed, "同页锚点应放行，实际是 \(anchorDecision)") // pragma: allowlist secret
        // 字符串形式的 about:blank# 与旧版 Foundation 编码后的 about:blank%23 也要放行，和 WebView 实际给出的地址一致。
        if let spelled = URL(string: "about:blank#section-2") {
            XCTAssertTrue(GenerativeToolNavigationGuard.evaluate(url: spelled, isInitialLoad: false).isAllowed) // pragma: allowlist secret
        }
        if let encodedAnchor = URL(string: "about:blank%23section-2") {
            XCTAssertTrue(GenerativeToolNavigationGuard.evaluate(url: encodedAnchor, isInitialLoad: false).isAllowed) // pragma: allowlist secret
            XCTAssertFalse(GenerativeToolNavigationGuard.evaluate(url: encodedAnchor, isInitialLoad: false, isMainFrame: false).isAllowed) // pragma: allowlist secret
        }

        // 拦截二次空导航与所有外链/本地文件/危险协议
        XCTAssertFalse(GenerativeToolNavigationGuard.evaluate(url: URL(string: "about:blank"), isInitialLoad: false).isAllowed)
        XCTAssertFalse(GenerativeToolNavigationGuard.evaluate(url: URL(string: "https://evil.example.com/steal"), isInitialLoad: false).isAllowed)
        XCTAssertFalse(GenerativeToolNavigationGuard.evaluate(url: URL(string: "http://127.0.0.1:8080"), isInitialLoad: false).isAllowed)
        XCTAssertFalse(GenerativeToolNavigationGuard.evaluate(url: URL(string: "file:///etc/passwd"), isInitialLoad: false).isAllowed)
        XCTAssertFalse(GenerativeToolNavigationGuard.evaluate(url: URL(string: "javascript:alert(1)"), isInitialLoad: false).isAllowed)
        XCTAssertFalse(GenerativeToolNavigationGuard.evaluate(url: URL(string: "mailto:leak@example.com"), isInitialLoad: false).isAllowed)
        XCTAssertFalse(GenerativeToolNavigationGuard.evaluate(url: URL(string: "https://evil.example.com"), isInitialLoad: true).isAllowed)
        XCTAssertFalse(GenerativeToolNavigationGuard.evaluate(url: URL(string: "about:blank"), isInitialLoad: true, isMainFrame: false).isAllowed)

        // 验证 HTML 构建器自动注入严格离线 CSP
        let fullHTML = "<!doctype html><html><head><title>Tool</title></head><body><h1>Hi</h1></body></html>"
        let securedFull = GenerativeToolHTMLBuilder.document(fullHTML, dark: true)
        XCTAssertTrue(securedFull.contains("Content-Security-Policy"))
        XCTAssertTrue(securedFull.contains("connect-src 'none'"))

        let fragment = "<div>Calculator</div>"
        let securedFrag = GenerativeToolHTMLBuilder.document(fragment, dark: false)
        XCTAssertTrue(securedFrag.contains("Content-Security-Policy"))
    }

    func testGenerativeToolSandboxBridgeHandlerListsReadsAndEnforcesSecurity() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-tool-bridge-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let manifest = try SessionDataSandboxBridge.materialize(
            files: [.init(name: "metrics.csv", content: "Key,Val\nLatency,42\nThroughput,1200")],
            sessionID: "tool-bridge-session",
            baseDirectory: tempRoot
        )

        // 1. listInputs
        let listReq = try XCTUnwrap(GenerativeToolRequest(body: [
            "requestId": "req-1",
            "callback": GenerativeToolSandboxBridgeHandler.listCallback,
            "args": [:]
        ]))
        let listRes = await GenerativeToolSandboxBridgeHandler.handle(
            request: listReq,
            manifest: manifest,
            codeExecEnabled: false,
            baseDirectory: tempRoot
        )
        XCTAssertTrue(listRes.ok)
        XCTAssertTrue(listRes.payloadJSON().contains("metrics.csv"))

        // 2. readInput (合法文件)
        let readReq = try XCTUnwrap(GenerativeToolRequest(body: [
            "requestId": "req-2",
            "callback": GenerativeToolSandboxBridgeHandler.readCallback,
            "args": ["name": "metrics.csv"]
        ]))
        let readRes = await GenerativeToolSandboxBridgeHandler.handle(
            request: readReq,
            manifest: manifest,
            codeExecEnabled: false,
            baseDirectory: tempRoot
        )
        XCTAssertTrue(readRes.ok)
        XCTAssertTrue(readRes.payloadJSON().contains("Throughput"))

        // 3. readInput (路径穿越拦截)
        let evilReadReq = try XCTUnwrap(GenerativeToolRequest(body: [
            "requestId": "req-3",
            "callback": GenerativeToolSandboxBridgeHandler.readCallback,
            "args": ["name": "../outside.txt"]
        ]))
        let evilReadRes = await GenerativeToolSandboxBridgeHandler.handle(
            request: evilReadReq,
            manifest: manifest,
            codeExecEnabled: false,
            baseDirectory: tempRoot
        )
        XCTAssertFalse(evilReadRes.ok)
        XCTAssertTrue(evilReadRes.error?.contains("路径穿越") == true)

        // 4. runAnalysis 在代码执行关闭时拒绝
        let runReq = try XCTUnwrap(GenerativeToolRequest(body: [
            "requestId": "req-4",
            "callback": GenerativeToolSandboxBridgeHandler.runCallback,
            "args": ["language": "python", "code": "print(1)"]
        ]))
        let runRes = await GenerativeToolSandboxBridgeHandler.handle(
            request: runReq,
            manifest: manifest,
            codeExecEnabled: false,
            baseDirectory: tempRoot
        )
        XCTAssertFalse(runRes.ok)
    }
}
