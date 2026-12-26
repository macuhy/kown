import Foundation
import XCTest
@testable import Kown

/// 覆盖 06 路四大核心能力：
/// 1) MCP 2.0 递归 JSON Schema、.mcp.json 导入、Keychain 敏感凭证隔离、细粒度工具禁用、内置 Kown MCP 扩展；
/// 2) 沙箱取消真杀进程与产物回收、CSV/ChartJSON 扩展识别、围栏代码块提取与匹配；
/// 3) 多搜索引擎请求构建与响应解析、SSRF 私网安全拦截、HTML-to-Markdown 正文提取、fetch_url 注册；
/// 4) 全定界符数学公式词法解析（$$/\[/$/\( + 跳过代码围栏 + 防货币误判）与 LaTeX AST 解析。
final class MCP2SandboxAndSearchTests: XCTestCase {

    // MARK: - 1. MCP 2.0 递归 JSON Schema

    func testRecursiveJSONSchemaPreservesNestedObjectArrayEnumAndRequired() {
        let schema: [String: Any] = [
            "type": "object",
            "properties": [
                "mode": [
                    "type": "string",
                    "description": "检索模式",
                    "enum": ["fast", "deep", "hybrid"]
                ],
                "filters": [
                    "type": "object",
                    "description": "过滤条件",
                    "properties": [
                        "author": ["type": "string", "description": "作者"],
                        "minScore": ["type": "number", "description": "最低分"]
                    ],
                    "required": ["author"]
                ],
                "tags": [
                    "type": "array",
                    "description": "标签列表",
                    "items": [
                        "type": "string",
                        "enum": ["swift", "mcp", "rag"]
                    ]
                ]
            ],
            "required": ["mode", "filters"]
        ]

        let params = MCPConnection.mapInputSchema(schema)
        XCTAssertEqual(params.required, ["mode", "filters"])
        XCTAssertNotNil(params.rawInputSchemaJSON)
        XCTAssertNotNil(params.rawInputSchema)

        // 向后兼容：浅层 type 对 object/array 仍降级为 string（保证未改动的客户端与既有单测 100% 兼容）
        XCTAssertEqual(params.properties["filters"]?.type, "string")
        XCTAssertEqual(params.properties["tags"]?.type, "string")

        // 递归元数据完整无损保留
        XCTAssertEqual(params.properties["mode"]?.enumValues, ["fast", "deep", "hybrid"])
        XCTAssertEqual(params.properties["filters"]?.resolvedType, "object")
        XCTAssertEqual(params.properties["filters"]?.nestedRequired, ["author"])
        XCTAssertEqual(params.properties["filters"]?.nestedProperties?["minScore"]?.resolvedType, "number")

        XCTAssertEqual(params.properties["tags"]?.resolvedType, "array")
        XCTAssertEqual(params.properties["tags"]?.items?.value.resolvedType, "string")
        XCTAssertEqual(params.properties["tags"]?.items?.value.enumValues, ["swift", "mcp", "rag"])

        // 原始 JSON Schema 可无损还原
        let effective = params.effectiveJSONSchemaObject()
        let effectiveProps = effective["properties"] as? [String: Any]
        let filtersObj = effectiveProps?["filters"] as? [String: Any]
        XCTAssertEqual(filtersObj?["type"] as? String, "object")
        XCTAssertEqual(filtersObj?["required"] as? [String], ["author"])
    }

    // MARK: - 2. MCP .mcp.json / claude_desktop_config.json 导入 & Keychain 隔离 & 工具过滤

    func testMCPConfigImporterSupportsClaudeDesktopAndHTTPFormats() throws {
        let json = #"""
        {
          "mcpServers": {
            "filesystem": {
              "command": "npx",
              "args": ["-y", "@modelcontextprotocol/server-filesystem", "/tmp"],
              "env": {
                "NODE_ENV": "production",
                "GITHUB_TOKEN": "ghp_secret_123"
              },
              "disabledTools": ["delete_file"]
            },
            "linear": {
              "url": "https://mcp.linear.app/sse",
              "headers": {
                "Authorization": "Bearer lin_secret_abc",
                "X-Workspace": "kown"
              }
            }
          }
        }
        """#

        let parsed = try MCPConfigImporter.parse(json)
        XCTAssertEqual(parsed.count, 2)

        let fs = try XCTUnwrap(parsed.first(where: { $0.name == "filesystem" }))
        XCTAssertEqual(fs.disabledTools, ["delete_file"])
        if case let .stdio(cmd, args, env) = fs.transport {
            XCTAssertEqual(cmd, "npx")
            XCTAssertEqual(args, ["-y", "@modelcontextprotocol/server-filesystem", "/tmp"])
            XCTAssertEqual(env["GITHUB_TOKEN"], "ghp_secret_123")
        } else {
            XCTFail("Expected stdio transport")
        }

        let linear = try XCTUnwrap(parsed.first(where: { $0.name == "linear" }))
        if case let .http(url, headers) = linear.transport {
            XCTAssertEqual(url, "https://mcp.linear.app/sse")
            XCTAssertEqual(headers["Authorization"], "Bearer lin_secret_abc")
            XCTAssertEqual(headers["X-Workspace"], "kown")
        } else {
            XCTFail("Expected http transport")
        }
    }

    func testMCPConfigImporterRejectsInvalidJSON() {
        XCTAssertThrowsError(try MCPConfigImporter.parse("{bad json")) { error in
            XCTAssertEqual(error as? MCPConfigImporter.ImportError, .invalidJSON)
        }
        XCTAssertThrowsError(try MCPConfigImporter.parse("{}")) { error in
            XCTAssertEqual(error as? MCPConfigImporter.ImportError, .noServersFound)
        }
    }

    @MainActor
    func testMCPStoreRedactsSecretsFromDiskAndHydratesFromKeychain() {
        let server = MCPServerConfig(
            name: "GitHub",
            transport: .stdio(
                command: "npx",
                args: ["-y", "@modelcontextprotocol/server-github"],
                env: [
                    "GITHUB_PERSONAL_ACCESS_TOKEN": "ghp_top_secret_999",
                    "LOG_LEVEL": "info"
                ]
            )
        )
        let (sanitized, secrets) = MCPStore.redactForDisk(server)
        XCTAssertEqual(secrets["env:GITHUB_PERSONAL_ACCESS_TOKEN"], "ghp_top_secret_999")
        XCTAssertNil(secrets["env:LOG_LEVEL"])
        if case let .stdio(_, _, env) = sanitized.transport {
            XCTAssertEqual(env["GITHUB_PERSONAL_ACCESS_TOKEN"], MCPServerConfig.redactedPlaceholder)
            XCTAssertEqual(env["LOG_LEVEL"], "info")
        } else {
            XCTFail("Expected stdio")
        }

        let restored = MCPStore.hydrateFromSecrets(sanitized, secrets: secrets)
        if case let .stdio(_, _, env) = restored.transport {
            XCTAssertEqual(env["GITHUB_PERSONAL_ACCESS_TOKEN"], "ghp_top_secret_999")
            XCTAssertEqual(env["LOG_LEVEL"], "info")
        } else {
            XCTFail("Expected stdio")
        }
    }

    func testMCPSessionFiltersDisabledTools() {
        let t1 = LLMTool(name: "mcp__fs__read_file", description: "read", parameters: ToolParameters(properties: [:], required: []))
        let t2 = LLMTool(name: "mcp__fs__delete_file", description: "delete", parameters: ToolParameters(properties: [:], required: []))
        let routes = [
            "mcp__fs__read_file": "read_file",
            "mcp__fs__delete_file": "delete_file"
        ]
        let filtered = MCPSession.filterEnabledTools(tools: [t1, t2], routes: routes, disabledTools: ["delete_file"])
        XCTAssertEqual(filtered.tools.map(\.name), ["mcp__fs__read_file"])
        XCTAssertEqual(filtered.routes, ["mcp__fs__read_file": "read_file"])
    }

    @MainActor
    func testMCPCatalogPresetsAndKownMCPServerScript() {
        let presetIDs = Set(MCPCatalogPresets.all.map(\.id))
        XCTAssertTrue(presetIDs.contains("filesystem"))
        XCTAssertTrue(presetIDs.contains("github"))
        XCTAssertTrue(presetIDs.contains("playwright"))
        XCTAssertTrue(presetIDs.contains("linear"))

        let script = KownMCPServerService.generatedServerScript
        XCTAssertTrue(script.contains("kown_search_knowledge"))
        XCTAssertTrue(script.contains("kown_add_memory"))
        XCTAssertTrue(script.contains("folders.json"))
    }

    @MainActor
    func testMCPStorePersistsRedactedJSONAndHydratesFromSecretBackend() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("kown-mcp-store-test-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let keysFile = tempDir.appendingPathComponent("apikeys.json")
        let restoreKeychain = KeychainStore.useBackendForTesting(
            JSONSecretStoreBackend(fileURLProvider: { keysFile })
        )
        defer { restoreKeychain() }

        let storeFile = tempDir.appendingPathComponent("mcp_servers.json")
        let store = MCPStore(storeURL: storeFile)
        let importedCount = try store.importFromJSON(#"""
        {
          "mcpServers": {
            "linear": {
              "url": "https://mcp.linear.app/sse",
              "headers": {
                "Authorization": "Bearer super_secret_linear_token",
                "X-Team": "core"
              }
            }
          }
        }
        """#)
        XCTAssertEqual(importedCount, 1)

        // 磁盘上的 mcp_servers.json 绝不包含明文密钥，只存占位符
        let rawDisk = try String(contentsOf: storeFile, encoding: .utf8)
        XCTAssertFalse(rawDisk.contains("super_secret_linear_token"))
        XCTAssertTrue(rawDisk.contains(MCPServerConfig.redactedPlaceholder))
        XCTAssertTrue(rawDisk.contains("core"))

        // 重新加载后从 Keychain 完整还原真实 Token
        let reloaded = MCPStore(storeURL: storeFile)
        XCTAssertEqual(reloaded.servers.count, 1)
        if case let .http(_, headers) = reloaded.servers[0].transport {
            XCTAssertEqual(headers["Authorization"], "Bearer super_secret_linear_token")
            XCTAssertEqual(headers["X-Team"], "core")
        } else {
            XCTFail("Expected http transport after reload")
        }
    }

    #if os(macOS)
    @MainActor
    func testKownMCPServerScriptHandlesKnowledgeSearchAndAddMemoryOverStdio() async throws {
        let nodePaths = ["/opt/homebrew/bin/node", "/usr/local/bin/node", "/usr/bin/node"]
        guard nodePaths.contains(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw XCTSkip("node not installed")
        }

        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("kown-mcp-e2e-\(UUID().uuidString)", isDirectory: true)
        let kbDir = tempDir.appendingPathComponent("knowledge", isDirectory: true)
        try fm.createDirectory(at: kbDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let folder = KnowledgeFolder(
            name: "架构设计",
            docs: [
                KnowledgeDoc(
                    name: "mcp-pool.md",
                    text: "MCPConnectionPool 复用活跃 stdio 连接并支持闲置自动回收。",
                    chunks: [DocChunk(text: "MCPConnectionPool 复用活跃 stdio 连接并支持闲置自动回收。", page: 3)]
                )
            ]
        )
        let kbData = try JSONEncoder().encode([folder])
        try kbData.write(to: kbDir.appendingPathComponent("folders.json"))

        let scriptURL = tempDir.appendingPathComponent("kown-mcp-server.js")
        try KownMCPServerService.generatedServerScript.write(to: scriptURL, atomically: true, encoding: .utf8)

        let serverCfg = MCPServerConfig(
            name: "Kown Local",
            transport: .stdio(
                command: "node",
                args: [scriptURL.path],
                env: ["KOWN_DATA_DIR": tempDir.path]
            )
        )
        let pool = MCPConnectionPool(idleTimeout: 60)
        defer { Task { await pool.closeAll() } }

        // 第一次获取：冷启动
        let first = try await pool.acquire(server: serverCfg)
        XCTAssertFalse(first.reused)
        XCTAssertTrue(first.routes.values.contains("kown_search_knowledge"))
        XCTAssertTrue(first.routes.values.contains("kown_add_memory"))

        // 第二次获取：连接池零冷启动复用
        let second = try await pool.acquire(server: serverCfg)
        XCTAssertTrue(second.reused)

        // 检索知识库
        let kbRes = try await pool.callTool(
            server: serverCfg,
            originalName: "kown_search_knowledge",
            argumentsJSON: #"{"query":"MCPConnectionPool"}"#
        )
        XCTAssertFalse(kbRes.isError)
        XCTAssertTrue(kbRes.content.contains("mcp-pool.md"))
        XCTAssertTrue(kbRes.content.contains("p.3"))

        // 写入长期记忆并验证 Swift MemoryItem 可直接无损解码
        let memRes = try await pool.callTool(
            server: serverCfg,
            originalName: "kown_add_memory",
            argumentsJSON: #"{"text":"用户偏好使用 Swift 6 StrictConcurrency","tags":["swift"],"pinned":true}"#
        )
        XCTAssertFalse(memRes.isError)
        let memData = try Data(contentsOf: tempDir.appendingPathComponent("memories.json"))
        let decodedMemories = try JSONDecoder().decode([MemoryItem].self, from: memData)
        XCTAssertEqual(decodedMemories.count, 1)
        XCTAssertEqual(decodedMemories[0].text, "用户偏好使用 Swift 6 StrictConcurrency")
        XCTAssertEqual(decodedMemories[0].tags, ["swift"])
        XCTAssertTrue(decodedMemories[0].pinned)
    }
    #endif

    // MARK: - 3. 多搜索引擎构建与解析 + SSRF 拦截 + HTML 正文提取 + fetch_url

    func testWebSearchConfigBackwardCompatibleDecoding() throws {
        let legacyJSON = #"{"enabled":true,"baseURL":"https://custom.fc.dev","resultLimit":8}"#
        let cfg = try JSONDecoder().decode(WebSearchConfig.self, from: Data(legacyJSON.utf8))
        XCTAssertTrue(cfg.enabled)
        XCTAssertEqual(cfg.baseURL, "https://custom.fc.dev")
        XCTAssertEqual(cfg.resultLimit, 8)
        XCTAssertEqual(cfg.engine, .firecrawl)
        XCTAssertNil(cfg.fallbackEngine)
    }

    func testMultiSearchRequestBuilderCoversAllFiveEngines() throws {
        let fc = try MultiSearchClient.buildRequest(engine: .firecrawl, baseURL: "https://api.firecrawl.dev", apiKey: "fc-123", query: "swift 6", limit: 5)
        XCTAssertEqual(fc.httpMethod, "POST")
        XCTAssertEqual(fc.url?.absoluteString, "https://api.firecrawl.dev/v1/search")
        XCTAssertEqual(fc.value(forHTTPHeaderField: "Authorization"), "Bearer fc-123")

        let tv = try MultiSearchClient.buildRequest(engine: .tavily, baseURL: "https://api.tavily.com", apiKey: "tvly-123", query: "swift 6", limit: 5)
        XCTAssertEqual(tv.httpMethod, "POST")
        XCTAssertEqual(tv.url?.absoluteString, "https://api.tavily.com/search")

        let exa = try MultiSearchClient.buildRequest(engine: .exa, baseURL: "https://api.exa.ai", apiKey: "exa-123", query: "swift 6", limit: 5)
        XCTAssertEqual(exa.httpMethod, "POST")
        XCTAssertEqual(exa.value(forHTTPHeaderField: "x-api-key"), "exa-123")

        let brave = try MultiSearchClient.buildRequest(engine: .brave, baseURL: "https://api.search.brave.com", apiKey: "bsa-123", query: "swift 6", limit: 5)
        XCTAssertEqual(brave.httpMethod, "GET")
        XCTAssertEqual(brave.value(forHTTPHeaderField: "X-Subscription-Token"), "bsa-123")
        XCTAssertTrue(brave.url?.absoluteString.contains("q=swift%206") == true)

        // SearXNG 自建零 Key
        let searx = try MultiSearchClient.buildRequest(engine: .searxng, baseURL: "https://search.example.org", apiKey: nil, query: "swift 6", limit: 5)
        XCTAssertEqual(searx.httpMethod, "GET")
        XCTAssertTrue(searx.url?.absoluteString.contains("format=json") == true)
        XCTAssertNil(searx.value(forHTTPHeaderField: "Authorization"))
    }

    func testMultiSearchResponseParsingForAllEngines() throws {
        let tavilyData = Data(#"{"results":[{"title":"T1","url":"https://t.io","content":"snippet t"}]}"#.utf8)
        let tvHits = try MultiSearchClient.parseResponse(engine: .tavily, data: tavilyData, limit: 5)
        XCTAssertEqual(tvHits.count, 1)
        XCTAssertEqual(tvHits.first?.engine, .tavily)
        XCTAssertEqual(tvHits.first?.snippet, "snippet t")

        let braveData = Data(#"{"web":{"results":[{"title":"B1","url":"https://b.io","description":"desc b"}]}}"#.utf8)
        let braveHits = try MultiSearchClient.parseResponse(engine: .brave, data: braveData, limit: 5)
        XCTAssertEqual(braveHits.first?.title, "B1")
        XCTAssertEqual(braveHits.first?.snippet, "desc b")

        let searxData = Data(#"{"results":[{"title":"S1","url":"https://s.io","content":"c1"},{"title":"S2","url":"https://s2.io","content":"c2"}]}"#.utf8)
        let searxHits = try MultiSearchClient.parseResponse(engine: .searxng, data: searxData, limit: 1)
        XCTAssertEqual(searxHits.count, 1)
        XCTAssertEqual(searxHits.first?.url, "https://s.io")
    }

    func testLocalWebFetcherSSRFBlocksPrivateAndNonHTTPURLs() {
        let blocked = [
            "http://localhost:8080/admin",
            "http://127.0.0.1/secret",
            "http://10.0.0.5/internal",
            "http://172.16.2.1/api",
            "http://192.168.1.1/router",
            "http://169.254.169.254/latest/meta-data/",
            "http://[::1]:3000/",
            "http://[fe80::1]/",
            "http://[fc00::1]/",
            "http://[::ffff:127.0.0.1]/",
            "http://2130706433/",
            "http://metadata.google.internal/computeMetadata/v1/",
            "file:///etc/passwd",
            "ftp://example.com/file"
        ]
        for url in blocked {
            XCTAssertThrowsError(try LocalWebFetcher.validateURL(url), "Should block SSRF/unsafe URL: \(url)")
        }

        XCTAssertNoThrow(try LocalWebFetcher.validateURL("https://developer.apple.com/documentation/swift"))
    }

    func testLocalWebFetcherExtractsCleanMarkdownFromHTML() {
        let html = """
        <!doctype html>
        <html>
          <head>
            <title>Swift &amp; Concurrency Guide</title>
            <style>body { color: red; }</style>
          </head>
          <body>
            <nav><a href="/home">Home</a></nav>
            <article>
              <h1>Structured Concurrency</h1>
              <p>Swift 6 brings <strong>data-race safety</strong> and cleaner async tasks for modern Apple platforms and server applications.</p>
              <p>Read the <a href="/docs/actors">Actors docs</a> for more details &amp; examples.</p>
              <ul>
                <li>Isolated state via actors</li>
                <li>Sendable checking at compile time</li>
              </ul>
              <pre><code>let x = 42</code></pre>
            </article>
            <footer>Copyright 2026</footer>
            <script>alert('xss')</script>
          </body>
        </html>
        """
        let extracted = LocalWebFetcher.extractMarkdown(
            fromHTML: html,
            baseURL: URL(string: "https://swift.org/guide")
        )
        XCTAssertEqual(extracted.title, "Swift & Concurrency Guide")
        XCTAssertTrue(extracted.markdown.contains("# Structured Concurrency"))
        XCTAssertTrue(extracted.markdown.contains("**data-race safety**"))
        XCTAssertTrue(extracted.markdown.contains("[Actors docs](https://swift.org/docs/actors)"))
        XCTAssertTrue(extracted.markdown.contains("- Isolated state via actors"))
        XCTAssertTrue(extracted.markdown.contains("let x = 42"))
        XCTAssertFalse(extracted.markdown.contains("alert('xss')"))
        XCTAssertFalse(extracted.markdown.contains("Copyright 2026"))
    }

    func testToolCatalogExposesFetchURLWithWebSearchAndParsesSource() {
        let session = WebSearchSession(config: .defaultConfig, apiKey: "fc-key")
        let tools = ToolCatalog.enabledTools(webSearch: session, deviceTools: false, extraToolNames: [])
        let names = Set(tools.map(\.name))
        XCTAssertTrue(names.contains("web_search"))
        XCTAssertTrue(names.contains("fetch_url"))

        let fetchRes = ToolResult(
            callID: "c1",
            name: ToolCatalog.fetchURL.name,
            content: #"{"url":"https://swift.org","title":"Swift","markdown":"Hello Swift"}"#,
            summary: "✓",
            isError: false
        )
        let refs = ToolRouter.sources(from: fetchRes)
        XCTAssertEqual(refs.count, 1)
        XCTAssertEqual(refs.first?.url, "https://swift.org")
        XCTAssertEqual(refs.first?.title, "Swift")
    }

    // MARK: - 4. 代码块提取匹配 + 扩展 Artifact + 沙箱产物收集与真杀取消

    @MainActor
    func testFencedCodeBlockExtractionAndMatching() {
        let md = """
        第一段：
        ```python
        print("block-1")
        ```
        第二段：
        ```python
        print("block-2")
        ```
        公式：
        ```latex
        \\frac{1}{2}
        ```
        """
        let blocks = MD.extractFencedBlocks(from: md)
        XCTAssertEqual(blocks.count, 3)
        XCTAssertEqual(blocks[0].language, "python")
        XCTAssertEqual(blocks[1].code, "print(\"block-2\")")
        XCTAssertTrue(blocks[2].isFormula)

        let matchedSecond = MarkdownFencedBlockMatcher.match(
            languageHint: "python",
            extractedContent: "print(\"block-2\")",
            in: blocks
        )
        XCTAssertEqual(matchedSecond?.index, 1)
        XCTAssertEqual(matchedSecond?.code, "print(\"block-2\")")
    }

    func testExtendedArtifactsDetectCSVAndChartJSON() {
        let csv = "Month,Revenue,Cost\n\"Jan, 2026\",120,80\nFeb,150,90"
        XCTAssertEqual(ArtifactBlock.detectExtendedKind(languageHint: "csv", source: csv), .csvTable)
        let table = CSVTableData.parse(csv)
        XCTAssertEqual(table?.headers, ["Month", "Revenue", "Cost"])
        XCTAssertEqual(table?.rows.first?.first, "Jan, 2026")
        XCTAssertEqual(table?.rows.count, 2)

        let chartJSON = #"{"type":"bar","title":"Q1 Sales","data":[{"label":"Jan","value":120},{"label":"Feb","value":150}]}"#
        XCTAssertEqual(ArtifactBlock.detectExtendedKind(languageHint: "chart-json", source: chartJSON), .chartJSON)
        XCTAssertEqual(ArtifactBlock.detectExtendedKind(languageHint: "json", source: chartJSON), .chartJSON)
        let spec = ChartJSONSpec.parse(chartJSON)
        XCTAssertEqual(spec?.title, "Q1 Sales")
        XCTAssertEqual(spec?.chartType, .bar)
        XCTAssertEqual(spec?.points.count, 2)

        // 普通非图表 JSON 不误判
        XCTAssertNil(ArtifactBlock.detectExtendedKind(languageHint: "json", source: #"{"name":"kown","version":2}"#))
    }

    func testSandboxCollectArtifactsFindsCSVAndChartAndExcludesScript() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("kown-artifact-test-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        try "print(1)".write(to: dir.appendingPathComponent("main.py"), atomically: true, encoding: .utf8)
        try "a,b\n1,2\n3,4".write(to: dir.appendingPathComponent("report.csv"), atomically: true, encoding: .utf8)
        try #"{"type":"line","labels":["A","B"],"values":[10,20]}"#.write(
            to: dir.appendingPathComponent("trend.json"), atomically: true, encoding: .utf8
        )

        let artifacts = CodeSandboxService.collectArtifacts(in: dir, excluding: ["main.py"])
        XCTAssertEqual(artifacts.map(\.filename), ["report.csv", "trend.json"])
        XCTAssertEqual(artifacts[0].kind, .csv)
        XCTAssertEqual(artifacts[1].kind, .chartJSON)
    }

    #if os(macOS)
    func testSandboxTaskCancellationKillsChildProcessPromptly() async {
        let start = Date()
        let task = Task {
            await CodeSandboxService.run(language: "python", code: "import time\ntime.sleep(25)\nprint('done')")
        }
        try? await Task.sleep(nanoseconds: 250_000_000)
        task.cancel()
        let result = await task.value
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertTrue(result.cancelled, "Cancelled sandbox task should terminate child process and mark cancelled")
        XCTAssertLessThan(elapsed, 4.0, "Process should be killed promptly on cancel instead of waiting 25-30s")
    }
    #endif

    // MARK: - 5. 全定界符数学公式词法解析与 LaTeX AST

    @MainActor
    func testMathDelimiterLexerSupportsBracketAndParenAndSkipsCodeAndCurrency() {
        let input = #"""
        单价 $5 和 $10.50，转义 \$x^2\$ 不转换。
        行内括号公式 \(a^2 + b^2 = c^2\) 与行内美元 $E=mc^2$。
        块级方括号公式：
        \[
        \int_0^\infty e^{-x^2} dx = \frac{\sqrt{\pi}}{2}
        \]
        ```python
        price = "$5"
        raw_math = r"\[x^2 + y^2\] and $$z^2$$ and \(a+b\)"
        ```
        行内代码 `$x^2$` 与 `\(a+b\)` 也应原样保留。
        """#

        let out = MD.stylizeMathForDisplay(input)
        XCTAssertTrue(out.contains("单价 $5 和 $10.50"))
        XCTAssertTrue(out.contains(#"\$x^2\$"#))
        XCTAssertTrue(out.contains("`a^2 + b^2 = c^2`"))
        XCTAssertTrue(out.contains("`E=mc^2`"))
        XCTAssertTrue(out.contains("```latex\n\\int_0^\\infty e^{-x^2} dx = \\frac{\\sqrt{\\pi}}{2}\n```"))
        // 代码围栏与行内代码内必须原样保留
        XCTAssertTrue(out.contains(#"raw_math = r"\[x^2 + y^2\] and $$z^2$$ and \(a+b\)""#))
        XCTAssertTrue(out.contains("`$x^2$`"))
        XCTAssertTrue(out.contains(#"`\(a+b\)`"#))
    }

    func testMathFormulaParserBuildsASTForFractionSqrtSumAndMatrix() {
        let frac = MathFormulaParser.parse(#"\frac{\sqrt{x+1}}{\alpha + \beta}"#)
        if case .fraction(let num, _) = frac {
            if case .sqrt = num {
                // ok
            } else {
                XCTFail("Expected sqrt in numerator, got \(num)")
            }
        } else {
            XCTFail("Expected fraction root, got \(frac)")
        }

        let sum = MathFormulaParser.parse(#"\sum_{i=1}^{n} i^2"#)
        if case .sequence(let nodes) = sum,
           case .bigOperator(let sym, let lower, let upper) = nodes.first {
            XCTAssertEqual(sym, "∑")
            XCTAssertNotNil(lower)
            XCTAssertNotNil(upper)
        } else {
            XCTFail("Expected bigOperator sum, got \(sum)")
        }

        let matrix = MathFormulaParser.parse(#"\begin{pmatrix} 1 & 2 \\ 3 & 4 \end{pmatrix}"#)
        if case .matrix(let kind, let rows) = matrix {
            XCTAssertEqual(kind, .paren)
            XCTAssertEqual(rows.count, 2)
            XCTAssertEqual(rows[0].count, 2)
            XCTAssertEqual(rows[1].count, 2)
        } else {
            XCTFail("Expected pmatrix AST, got \(matrix)")
        }
    }
}
