import CoreGraphics
import CoreText
import Foundation
import PDFKit
import XCTest
@testable import Kown

/// 覆盖第 07 路核心能力:
/// 1. 万级历史会话 SQLite FTS5 持久化索引、中文 CJK 二元分词检索、Turn 精准定位、分页与按需拉回、跨对话召回;
/// 2. 扫描件 PDF 本机 Vision OCR 自动兜底、原生 PDF 载荷保留、以及纯 Swift Office(.docx/.pptx/.xlsx) & EPUB 归档提取;
/// 3. 本地/Obsidian 活目录 mtime/哈希增量同步、`[[双链]]` & YAML frontmatter 标签与知识图谱实体枢纽;
/// 4. 长期记忆冲突自动演化时间轴(`supersedesID` / `supersededAt`)与 BM25 + 句向量语义混合检索。
final class SQLiteSearchRAGAndMemoryTests: XCTestCase {

    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-feat07-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - 1. SQLite FTS5 超 100 条会话索引 / 中文检索 / 分页 / 按需拉回 / 跨对话召回

    @MainActor
    func testSQLiteFTS5Beyond100ConversationsSearchPaginationAndRecall() async throws {
        let convDir = tempDir.appendingPathComponent("conversations", isDirectory: true)
        try FileManager.default.createDirectory(at: convDir, withIntermediateDirectories: true)
        let dbURL = tempDir.appendingPathComponent("index.sqlite")
        let db = ConversationIndexDB(url: dbURL)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601

        // 构造 135 个历史会话(超过 maxLoadedOnStartup = 100 上限),
        // 其中第 125 条(较早)含独特的中文+英文关键词,位于第 2 个 Turn。
        let totalCount = 135
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        var targetConvID = UUID()
        var targetTurnID = UUID()
        var allIDsByRecency: [UUID] = []

        for i in 0..<totalCount {
            let convDate = baseDate.addingTimeInterval(Double(i * 60))
            let convID = UUID()
            var turns: [Turn] = [
                Turn(prompt: "日常讨论编号 \(i)", systemPrompt: "", responses: ["p1": "普通回复 \(i)"])
            ]
            var title = "常规会话 \(i)"
            if i == 10 {
                // 最旧的一批(倒序排名第 125 位,必在 startup 100 条之外!)
                targetConvID = convID
                title = "量子计算调研笔记"
                let specialTurn = Turn(
                    prompt: "如何设计量子退火算法与 SQLite 混合检索方案?",
                    systemPrompt: "",
                    responses: ["p1": "建议结合 FTS5 倒排与 CJK 二元分词实现毫秒级全量检索。"]
                )
                targetTurnID = specialTurn.id
                turns.append(specialTurn)
            }
            let conv = Conversation(
                id: convID,
                title: title,
                mode: .direct,
                createdAt: convDate,
                updatedAt: convDate,
                turns: turns
            )
            let fileURL = convDir.appendingPathComponent("\(convID.uuidString).json")
            try encoder.encode(conv).write(to: fileURL)
            try FileManager.default.setAttributes([.modificationDate: convDate], ofItemAtPath: fileURL.path)
            allIDsByRecency.append(convID)
        }
        allIDsByRecency.reverse() // 最新在前

        // 1) 启动只加载最近 100 条 → 目标旧会话不在内存
        let startupLoaded = ConversationStore.loadAll(from: convDir)
        XCTAssertEqual(startupLoaded.count, ConversationStore.maxLoadedOnStartup)
        XCTAssertFalse(startupLoaded.contains { $0.id == targetConvID }, "第 125 条旧会话不应在启动前 100 条内存中")

        // 2) 增量同步磁盘目录到 SQLite FTS5
        let stats1 = db.syncDirectory(convDir)
        XCTAssertEqual(stats1.scanned, totalCount)
        XCTAssertEqual(stats1.indexed, totalCount)
        XCTAssertEqual(stats1.removed, 0)
        XCTAssertEqual(stats1.totalCount, totalCount)

        // 二次同步无改动 → 0 重解码
        let stats2 = db.syncDirectory(convDir)
        XCTAssertEqual(stats2.indexed, 0, "mtime 未变化的文件不应重复解码入库")
        XCTAssertEqual(stats2.removed, 0)

        // 3) 混合搜索穿透 100 条上限,中文 + 英文 AND 检索并精准定位到 Turn #1
        let searchIndex = ConversationSearchIndex(indexDB: db)
        await searchIndex.rebuild(startupLoaded)

        let hits = searchIndex.search("量子退火算法 SQLite")
        XCTAssertEqual(hits.count, 1)
        let hit = try XCTUnwrap(hits.first)
        XCTAssertEqual(hit.id, targetConvID)
        XCTAssertEqual(hit.turnID, targetTurnID, "应精准定位到命中的 Turn ID")
        XCTAssertEqual(hit.turnIndex, 1)
        XCTAssertTrue(hit.isOnDiskOnly, "未加载进内存的历史会话应标记为 isOnDiskOnly")
        XCTAssertEqual(hit.conversationTitle, "量子计算调研笔记")
        XCTAssertNotNil(hit.highlight)

        // 验证无 bigram 跨界误命中
        XCTAssertTrue(searchIndex.search("算法检索方案不存在词").isEmpty)

        // 4) ConversationRecall 跨对话召回同样穿透 100 条上限
        let recallBlock = ConversationRecall.recallBlock(
            corpus: startupLoaded,
            query: "量子退火算法 SQLite 检索",
            excluding: nil,
            topK: 3,
            indexDB: db
        )
        XCTAssertNotNil(recallBlock)
        XCTAssertTrue(recallBlock?.contains("量子计算调研笔记") == true)

        // 5) 分页加载加载剩余 35 条(无重复)
        let loadedIDSet = Set(startupLoaded.map(\.id))
        let page2 = ConversationStore.loadPage(
            from: convDir,
            offset: 0,
            limit: 50,
            excluding: loadedIDSet,
            indexDB: db
        )
        XCTAssertEqual(page2.count, totalCount - ConversationStore.maxLoadedOnStartup)
        XCTAssertTrue(page2.contains { $0.id == targetConvID })
        XCTAssertTrue(Set(page2.map(\.id)).isDisjoint(with: loadedIDSet))

        // 6) AppViewModel+HistoryPagination 按需拉回 + 跳回目标 Turn
        let vm = AppViewModel()
        vm.conversations = startupLoaded
        XCTAssertFalse(vm.conversations.contains { $0.id == targetConvID })
        let opened = vm.openConversationByID(targetConvID, scrollToTurnID: targetTurnID, from: convDir)
        XCTAssertTrue(opened)
        XCTAssertEqual(vm.selectedConversationID, targetConvID)
        XCTAssertEqual(vm.pendingScrollTurnID, targetTurnID)
        XCTAssertTrue(vm.conversations.contains { $0.id == targetConvID })

        // 7) 删除磁盘文件后增量同步自动清理索引
        let targetFile = convDir.appendingPathComponent("\(targetConvID.uuidString).json")
        try FileManager.default.removeItem(at: targetFile)
        let stats3 = db.syncDirectory(convDir)
        XCTAssertEqual(stats3.removed, 1)
        XCTAssertTrue(db.search(query: "量子退火算法").isEmpty)
    }

    // MARK: - 2. Office OOXML (.docx / .pptx / .xlsx) & EPUB 纯 Swift 归档提取

    func testOfficeAndEPUBInMemoryArchiveExtraction() throws {
        // 2a) DOCX (含段落、表格与分页符)
        let docxXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
          <w:body>
            <w:p><w:r><w:t>第一页产品需求文档</w:t></w:r></w:p>
            <w:tbl>
              <w:tr>
                <w:tc><w:p><w:r><w:t>模块</w:t></w:r></w:p></w:tc>
                <w:tc><w:p><w:r><w:t>状态</w:t></w:r></w:p></w:tc>
              </w:tr>
              <w:tr>
                <w:tc><w:p><w:r><w:t>SQLite索引</w:t></w:r></w:p></w:tc>
                <w:tc><w:p><w:r><w:t>完成</w:t></w:r></w:p></w:tc>
              </w:tr>
            </w:tbl>
            <w:p><w:r><w:br w:type="page"/><w:t>第二页架构设计细节</w:t></w:r></w:p>
          </w:body>
        </w:document>
        """
        let docxData = OfficeAndEPUBExtractor.ZipArchive.create(
            entries: [("word/document.xml", Data(docxXML.utf8))],
            compress: true
        )
        let docxURL = tempDir.appendingPathComponent("spec.docx")
        try docxData.write(to: docxURL)
        let docxDoc = try DocumentIngestor.ingestFile(at: docxURL)
        XCTAssertTrue(docxDoc.text.contains("第一页产品需求文档"))
        XCTAssertTrue(docxDoc.text.contains("| SQLite索引 | 完成 |"))
        XCTAssertTrue(docxDoc.text.contains("第二页架构设计细节"))
        XCTAssertEqual(docxDoc.pageCount, 2)

        // 2b) PPTX (3 页幻灯片 + 演讲者备注,保留精确 1-based 页码)
        let slide1 = """
        <p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">
          <p:cSld><p:spTree><p:sp><p:txBody><a:p><a:r><a:t>封面:Kown 年度规划</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld>
        </p:sld>
        """
        let slide2 = """
        <p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">
          <p:cSld><p:spTree><p:sp><p:txBody><a:p><a:r><a:t>第二页核心指标提升 300%</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld>
        </p:sld>
        """
        let notes2 = """
        <p:notes xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">
          <p:cSld><p:spTree><p:sp><p:txBody><a:p><a:r><a:t>演讲提醒:强调本地离线隐私优势</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld>
        </p:notes>
        """
        let pptxData = OfficeAndEPUBExtractor.ZipArchive.create(
            entries: [
                ("ppt/slides/slide1.xml", Data(slide1.utf8)),
                ("ppt/slides/slide2.xml", Data(slide2.utf8)),
                ("ppt/notesSlides/notesSlide2.xml", Data(notes2.utf8))
            ],
            compress: true
        )
        let pptxURL = tempDir.appendingPathComponent("deck.pptx")
        try pptxData.write(to: pptxURL)
        let pptxDoc = try DocumentIngestor.ingestFile(at: pptxURL)
        XCTAssertEqual(pptxDoc.pageCount, 2)
        let pptxChunks = try XCTUnwrap(pptxDoc.chunks)
        XCTAssertEqual(pptxChunks.first(where: { $0.text.contains("封面") })?.page, 1)
        XCTAssertEqual(pptxChunks.first(where: { $0.text.contains("核心指标") })?.page, 2)
        XCTAssertTrue(pptxDoc.text.contains("本地离线隐私优势"))

        // 2c) XLSX (共享字符串 + 稀疏列坐标 -> Markdown 表格)
        let sharedStrings = """
        <sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
          <si><t>姓名</t></si>
          <si><t>分数</t></si>
          <si><t>备注</t></si>
          <si><t>张三</t></si>
          <si><t>优秀</t></si>
        </sst>
        """
        let workbook = """
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
          <sheets><sheet name="成绩单" sheetId="1" r:id="rId1"/></sheets>
        </workbook>
        """
        let rels = """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Target="worksheets/sheet1.xml"/>
        </Relationships>
        """
        let sheet1 = """
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
          <sheetData>
            <row r="1">
              <c r="A1" t="s"><v>0</v></c>
              <c r="B1" t="s"><v>1</v></c>
              <c r="C1" t="s"><v>2</v></c>
            </row>
            <row r="2">
              <c r="A2" t="s"><v>3</v></c>
              <c r="B2"><v>98</v></c>
              <c r="C2" t="s"><v>4</v></c>
            </row>
          </sheetData>
        </worksheet>
        """
        let xlsxData = OfficeAndEPUBExtractor.ZipArchive.create(
            entries: [
                ("xl/sharedStrings.xml", Data(sharedStrings.utf8)),
                ("xl/workbook.xml", Data(workbook.utf8)),
                ("xl/_rels/workbook.xml.rels", Data(rels.utf8)),
                ("xl/worksheets/sheet1.xml", Data(sheet1.utf8))
            ],
            compress: true
        )
        let xlsxURL = tempDir.appendingPathComponent("scores.xlsx")
        try xlsxData.write(to: xlsxURL)
        let xlsxDoc = try DocumentIngestor.ingestFile(at: xlsxURL)
        XCTAssertTrue(xlsxDoc.text.contains("## 成绩单"))
        XCTAssertTrue(xlsxDoc.text.contains("| 姓名 | 分数 | 备注 |"))
        XCTAssertTrue(xlsxDoc.text.contains("| --- | --- | --- |"))
        XCTAssertTrue(xlsxDoc.text.contains("| 张三 | 98 | 优秀 |"))

        // 2d) EPUB (container.xml -> content.opf spine -> XHTML 章节)
        let containerXML = """
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
        </container>
        """
        let opfXML = """
        <package xmlns="http://www.idpf.org/2007/opf">
          <manifest>
            <item id="ch1" href="text/ch1.xhtml" media-type="application/xhtml+xml"/>
            <item id="ch2" href="text/ch2.xhtml" media-type="application/xhtml+xml"/>
          </manifest>
          <spine>
            <itemref idref="ch1"/>
            <itemref idref="ch2"/>
          </spine>
        </package>
        """
        let ch1 = "<html><head><title>SkipHead</title><style>body{color:red;}</style></head><body><h1>第一章 启程</h1><p>Swift &amp; RAG 实战指南。</p></body></html>"
        let ch2 = "<html><body><h2>第二章 深化</h2><script>console.log('ignore')</script><p>离线知识引擎设计。</p></body></html>"
        let epubData = OfficeAndEPUBExtractor.ZipArchive.create(
            entries: [
                ("META-INF/container.xml", Data(containerXML.utf8)),
                ("OEBPS/content.opf", Data(opfXML.utf8)),
                ("OEBPS/text/ch1.xhtml", Data(ch1.utf8)),
                ("OEBPS/text/ch2.xhtml", Data(ch2.utf8))
            ],
            compress: true
        )
        let epubURL = tempDir.appendingPathComponent("book.epub")
        try epubData.write(to: epubURL)
        let epubDoc = try DocumentIngestor.ingestFile(at: epubURL)
        XCTAssertEqual(epubDoc.pageCount, 2)
        XCTAssertTrue(epubDoc.text.contains("第一章 启程"))
        XCTAssertTrue(epubDoc.text.contains("Swift & RAG 实战指南"))
        XCTAssertTrue(epubDoc.text.contains("离线知识引擎设计"))
        XCTAssertFalse(epubDoc.text.contains("console.log"))
        XCTAssertEqual(epubDoc.chunks?.first(where: { $0.text.contains("第二章") })?.page, 2)
    }

    // MARK: - 3. 扫描件 PDF Vision OCR 自动兜底与原生 PDF 载荷保留

    func testScannedPDFVisionOCRFallbackAndRawPDFPreservation() throws {
        // 3a) 生成纯位图扫描件 PDF(无任何 PDF 文本层,仅含栅格化文字图像)
        let scannedURL = tempDir.appendingPathComponent("scanned-invoice.pdf")
        try createImageOnlyScannedPDF(
            at: scannedURL,
            pages: ["KOWN OCR VERIFIED 2026", "SECOND PAGE SCANNED RECEIPT"]
        )

        // 确认 PDFKit 原生文本层为空
        let rawDoc = try XCTUnwrap(PDFDocument(url: scannedURL))
        XCTAssertEqual(rawDoc.pageCount, 2)
        XCTAssertTrue((rawDoc.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      "测试夹具应为无文本层的纯图片扫描件 PDF")

        // 使用真实本机 Apple Vision OCRService 端到端加载 PDF 附件（在受限无 GPU/沙箱环境下应安全降级不崩溃）
        let payload = try AttachmentLoader.loadPDF(at: scannedURL)
        XCTAssertEqual(payload.pageCount, 2)
        XCTAssertNotNil(payload.rawPDFData, "应保留原生 PDF 字节载荷")
        XCTAssertEqual(payload.rawPDFData?.count, try Data(contentsOf: scannedURL).count)
        if payload.ocrAppliedPages >= 1 {
            XCTAssertTrue(
                payload.extractedText.localizedCaseInsensitiveContains("KOWN")
                    || payload.extractedText.localizedCaseInsensitiveContains("2026")
                    || payload.extractedText.localizedCaseInsensitiveContains("RECEIPT"),
                "Vision OCR 应识别出扫描图上的清晰文字,实际输出: \(payload.extractedText)"
            )
        } else {
            // 受限沙箱或无 GPU/ANE 运行环境下 Vision 可能返回错误并降级为空，此时仍需保留原生 PDF 且输出非空占位说明。
            XCTAssertFalse(
                payload.extractedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                "Vision OCR 不可用时应安全降级并保留非空占位说明"
            )
        }

        // 确定性注入 OCR 回调验证扫描件 PDF 渲染 -> 逐页 OCR 兜底 -> 原生 PDF 载荷保留全链路
        let attachmentOCRStub = PageOCRStub()
        let stubPayload = try AttachmentLoader.loadPDF(at: scannedURL) { _ in
            attachmentOCRStub.nextPageText()
        }
        XCTAssertEqual(stubPayload.pageCount, 2)
        XCTAssertEqual(stubPayload.ocrAppliedPages, 2)
        XCTAssertEqual(stubPayload.rawPDFData?.count, try Data(contentsOf: scannedURL).count)
        XCTAssertTrue(stubPayload.extractedText.contains("第一页扫描合同"))
        XCTAssertTrue(stubPayload.extractedText.contains("第二页违约条款"))

        // 3b) DocumentIngestor 逐页 OCR 并保留精准 1-based 页码
        let counter = PageOCRStub()
        let ingested = try DocumentIngestor.ingestPDF(at: scannedURL) { _ in
            counter.nextPageText()
        }
        XCTAssertEqual(ingested.pageCount, 2)
        let chunks = try XCTUnwrap(ingested.chunks)
        XCTAssertEqual(chunks.first(where: { $0.text.contains("第一页扫描合同") })?.page, 1)
        XCTAssertEqual(chunks.first(where: { $0.text.contains("第二页违约条款") })?.page, 2)

        // 3c) 全空白 PDF 也不再抛 .pdfNoText 失败
        let blankURL = tempDir.appendingPathComponent("blank.pdf")
        try createBlankPDF(at: blankURL)
        let blankPayload = try AttachmentLoader.loadPDF(at: blankURL) { _ in nil }
        XCTAssertNotNil(blankPayload.rawPDFData)
        XCTAssertFalse(blankPayload.extractedText.isEmpty)
        let blankIngested = try DocumentIngestor.ingestPDF(at: blankURL) { _ in nil }
        XCTAssertEqual(blankIngested.pageCount, 1)
    }

    // MARK: - 4. 本地 / Obsidian 活目录增量同步 + 双链 & YAML 标签 + 知识图谱实体枢纽

    func testObsidianLiveFolderSyncAndEntityHubGraph() throws {
        let vaultDir = tempDir.appendingPathComponent("ObsidianVault", isDirectory: true)
        try FileManager.default.createDirectory(
            at: vaultDir.appendingPathComponent(".obsidian", isDirectory: true),
            withIntermediateDirectories: true
        )

        let note1URL = vaultDir.appendingPathComponent("Architecture.md")
        let note1Content = """
        ---
        tags:
          - Swift
          - LocalRAG
        ---
        # 系统架构
        本文介绍 Kown 的本地检索引擎,关联笔记见 [[MemoryDesign|记忆设计]] 与 [[SQLiteIndex#FTS5]]。
        """
        try note1Content.write(to: note1URL, atomically: true, encoding: .utf8)

        let note2URL = vaultDir.appendingPathComponent("MemoryDesign.md")
        let note2Content = """
        ---
        tags: [LocalRAG, MemoryEvolution]
        ---
        # 记忆演化设计
        基于 [[Architecture]] 的语义检索,记录新旧事实冲突时间轴。
        """
        try note2Content.write(to: note2URL, atomically: true, encoding: .utf8)

        // 首次增量同步
        let initialFolder = KnowledgeFolder(name: "我的笔记库")
        let (synced1, report1) = KnowledgeFolderWatcher.syncFolder(initialFolder, at: vaultDir)
        XCTAssertTrue(report1.isObsidianVault)
        XCTAssertEqual(report1.added, 2)
        XCTAssertEqual(report1.updated, 0)
        XCTAssertEqual(report1.removed, 0)

        let archDoc = try XCTUnwrap(synced1.docs.first { $0.name == "Architecture.md" })
        XCTAssertEqual(archDoc.frontmatterTags, ["Swift", "LocalRAG"])
        XCTAssertEqual(archDoc.wikiLinks, ["MemoryDesign", "SQLiteIndex"])

        // 无变更二次同步 → 全部 unchanged
        let (synced2, report2) = KnowledgeFolderWatcher.syncFolder(synced1, at: vaultDir)
        XCTAssertEqual(report2.added, 0)
        XCTAssertEqual(report2.updated, 0)
        XCTAssertEqual(report2.unchanged, 2)

        // 仅修改 mtime 但内容不变 → 哈希命中仍 unchanged
        let futureDate = Date().addingTimeInterval(120)
        try FileManager.default.setAttributes([.modificationDate: futureDate], ofItemAtPath: note1URL.path)
        let (synced3, report3) = KnowledgeFolderWatcher.syncFolder(synced2, at: vaultDir)
        XCTAssertEqual(report3.updated, 0)
        XCTAssertEqual(report3.unchanged, 2)

        // 修改 note2 内容 + 删除 note1 → updated == 1, removed == 1,且 note2 保留原 doc.id
        let oldNote2ID = try XCTUnwrap(synced3.docs.first { $0.name == "MemoryDesign.md" }?.id)
        try (note2Content + "\n补充:支持版本链回溯。").write(to: note2URL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(240)],
            ofItemAtPath: note2URL.path
        )
        try FileManager.default.removeItem(at: note1URL)

        let (synced4, report4) = KnowledgeFolderWatcher.syncFolder(synced3, at: vaultDir)
        XCTAssertEqual(report4.updated, 1)
        XCTAssertEqual(report4.removed, 1)
        XCTAssertEqual(synced4.docs.count, 1)
        XCTAssertEqual(synced4.docs.first?.id, oldNote2ID, "增量更新应保留原文档 ID 以维持引用稳定")

        // 知识图谱双链直连与实体枢纽节点
        let graphNodes: [GraphNode] = synced1.docs.map { doc in
            GraphNode(
                id: "doc-\(doc.id.uuidString)",
                kind: .knowledge,
                title: doc.name,
                subtitle: "知识库",
                embedText: doc.text,
                refID: doc.id,
                entities: doc.frontmatterTags ?? [],
                wikiLinks: doc.wikiLinks ?? []
            )
        }
        let memNode = GraphNode(
            id: "mem-1",
            kind: .memory,
            title: "项目采用 LocalRAG",
            subtitle: "长期记忆",
            embedText: "用户的项目采用 LocalRAG 引擎",
            refID: UUID(),
            entities: ["LocalRAG"]
        )
        let structural = KnowledgeGraphService.synthesizeStructuralLinksAndHubs(from: graphNodes + [memNode])
        // 验证双链直连: Architecture.md <-> MemoryDesign.md
        let archID = "doc-\(archDoc.id.uuidString)"
        let memDocID = "doc-\(try XCTUnwrap(synced1.docs.first { $0.name == "MemoryDesign.md" }?.id).uuidString)"
        XCTAssertTrue(structural.edges.contains(GraphEdge(a: archID, b: memDocID, weight: 0.92)),
                      "Obsidian [[双链]] 应在知识图谱中直连两篇文档")
        // 验证共享实体 LocalRAG 生成实体枢纽节点并连接三方
        let ragHub = structural.hubNodes.first { $0.id == "entity-localrag" }
        XCTAssertNotNil(ragHub)
        XCTAssertEqual(ragHub?.isEntityHub, true)
        XCTAssertTrue(structural.edges.contains(GraphEdge(a: "entity-localrag", b: archID, weight: 0.85)))
        XCTAssertTrue(structural.edges.contains(GraphEdge(a: "entity-localrag", b: "mem-1", weight: 0.85)))
    }

    // MARK: - 5. 记忆冲突演化时间轴 & BM25 + 语义混合召回

    func testMemoryConflictEvolutionTimelineAndHybridRetrieval() throws {
        XCTAssertGreaterThanOrEqual(MemoryStore.maxItems, 2000, "长期记忆容量上限应提升至 2000+")

        let convOld = UUID()
        let convNew = UUID()
        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = Date(timeIntervalSince1970: 1_700_086_400)

        // 1) 初始记忆(置顶)
        let oldMemory = MemoryItem(
            text: "用户目前居住在上海",
            createdAt: t1,
            sourceConversationID: convOld,
            pinned: true,
            category: .fact,
            entities: ["居住地", "上海"]
        )
        let otherMemory = MemoryItem(
            text: "用户的核心项目使用 Swift 与 SQLite 开发",
            createdAt: t1,
            sourceConversationID: convOld,
            category: .project,
            entities: ["Swift", "SQLite"]
        )
        let existing = [oldMemory, otherMemory]

        // 2) MemoryExtractor 构建带旧记忆上下文的 prompt 并解析 [UPDATE #M1] 冲突替换
        let prompt = MemoryExtractor.buildPrompt(
            newTurns: [Turn(prompt: "我上个月已经从上海搬到北京定居了", systemPrompt: "")],
            existingMemories: existing
        )
        XCTAssertTrue(prompt.contains("[M1]"))
        XCTAssertTrue(prompt.contains("用户目前居住在上海"))

        let modelOutput = """
        [UPDATE #M1][事实][居住地,北京] 用户现已搬到北京定居
        [NEW][偏好][回答风格] 喜欢简洁带代码示例的技术解答
        """
        let proposals = MemoryExtractor.parseStructured(modelOutput, existingMemories: existing)
        XCTAssertEqual(proposals.count, 2)
        XCTAssertEqual(proposals[0].supersedesID, oldMemory.id)
        XCTAssertEqual(proposals[0].category, .fact)
        XCTAssertEqual(proposals[0].entities, ["居住地", "北京"])
        XCTAssertNil(proposals[1].supersedesID)
        XCTAssertEqual(proposals[1].category, .preference)

        // 3) 应用冲突演化提案
        let step1 = MemoryStore.applyUpdateProposal(
            proposals[0],
            to: existing,
            sourceConversationID: convNew,
            now: t2
        )
        let insertedNew = try XCTUnwrap(step1.inserted)
        let updatedOld = try XCTUnwrap(step1.items.first { $0.id == oldMemory.id })

        XCTAssertTrue(updatedOld.isSuperseded, "过时旧记忆应被自动标记为 superseded")
        XCTAssertEqual(updatedOld.supersededByID, insertedNew.id)
        XCTAssertFalse(updatedOld.pinned, "旧记忆置顶权应迁移到最新版本")
        XCTAssertEqual(insertedNew.supersedesID, oldMemory.id)
        XCTAssertTrue(insertedNew.pinned, "新记忆应继承原置顶状态")

        // 4) 注入检索绝不召回已取代的旧记忆(防上下文污染)
        let injectable = MemoryStore.filterInjectable(items: step1.items, personaID: nil)
        XCTAssertFalse(injectable.contains { $0.id == oldMemory.id })
        XCTAssertTrue(injectable.contains { $0.id == insertedNew.id })

        let selected = MemoryStore.selectForInjection(items: step1.items, query: "我住在哪个城市", topK: 5)
        XCTAssertTrue(selected.contains { $0.id == insertedNew.id })
        XCTAssertFalse(selected.contains { $0.id == oldMemory.id })

        // 5) 实体演化时间轴与版本链回溯
        let chain = MemoryStore.versionChain(for: oldMemory.id, in: step1.items)
        XCTAssertEqual(chain.map(\.id), [insertedNew.id, oldMemory.id])

        let timelines = MemoryStore.entityTimelines(from: step1.items)
        let residenceTimeline = try XCTUnwrap(timelines.first { $0.entity == "居住地" })
        XCTAssertTrue(residenceTimeline.hasEvolution)
        XCTAssertEqual(residenceTimeline.activeCount, 1)
        XCTAssertEqual(residenceTimeline.supersededCount, 1)
        XCTAssertEqual(residenceTimeline.items.first?.id, insertedNew.id)

        // 6) BM25 + 句向量语义混合检索:即使零关键词重叠,高语义相似记忆仍可被召回,无关记忆仍被门槛拦下
        let semanticMem = MemoryItem(text: "用户擅长关系型数据库索引调优", category: .fact)
        let noiseMem = MemoryItem(text: "用户周末喜欢去海边冲浪", category: .preference)
        let hybridPicked = MemoryStore.selectForInjection(
            items: [semanticMem, noiseMem],
            query: "如何加速 SQL 查询性能",
            topK: 3
        ) { _, candidates in
            // 模拟句向量相似度:semanticMem 0.84 (≥ 阈值), noiseMem 0.12 (< 阈值)
            candidates.enumerated().map { idx, item in
                (idx, item.id == semanticMem.id ? 0.84 : 0.12)
            }
        }
        XCTAssertEqual(hybridPicked.map(\.id), [semanticMem.id], "混合检索应通过语义通道召回高相似记忆并过滤低相似噪声")

        // 7) Codable 新旧字段完整往返
        let encoded = try JSONEncoder().encode(step1.items)
        let decoded = try JSONDecoder().decode([MemoryItem].self, from: encoded)
        let decodedNew = try XCTUnwrap(decoded.first { $0.id == insertedNew.id })
        let decodedOld = try XCTUnwrap(decoded.first { $0.id == oldMemory.id })
        XCTAssertEqual(decodedNew.supersedesID, oldMemory.id)
        XCTAssertEqual(decodedNew.category, .fact)
        XCTAssertTrue(decodedOld.isSuperseded)
        XCTAssertEqual(decodedOld.supersededByID, insertedNew.id)
    }

    // MARK: - 测试夹具辅助

    private final class PageOCRStub: @unchecked Sendable {
        private let lock = NSLock()
        private var index = 0
        private let texts = [
            "第一页扫描合同:甲方与乙方签署长期合作协议。",
            "第二页违约条款:逾期交付按日千分之一计息。"
        ]
        func nextPageText() -> String? {
            lock.lock()
            defer { lock.unlock() }
            guard index < texts.count else { return nil }
            let t = texts[index]
            index += 1
            return t
        }
    }

    /// 渲染文字为纯位图 CGImage 并写入无文本层的扫描件 PDF。
    private func createImageOnlyScannedPDF(at url: URL, pages: [String]) throws {
        var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 300)
        guard let pdfCtx = CGContext(url as CFURL, mediaBox: &mediaBox, nil) else {
            XCTFail("无法创建测试 PDF 上下文")
            return
        }
        for pageText in pages {
            guard let img = renderTextToBitmap(pageText, width: 1200, height: 500) else {
                XCTFail("无法渲染扫描位图")
                return
            }
            pdfCtx.beginPDFPage(nil)
            pdfCtx.draw(img, in: mediaBox)
            pdfCtx.endPDFPage()
        }
        pdfCtx.closePDF()
    }

    private func createBlankPDF(at url: URL) throws {
        var mediaBox = CGRect(x: 0, y: 0, width: 300, height: 300)
        guard let pdfCtx = CGContext(url as CFURL, mediaBox: &mediaBox, nil) else { return }
        pdfCtx.beginPDFPage(nil)
        pdfCtx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        pdfCtx.fill(mediaBox)
        pdfCtx.endPDFPage()
        pdfCtx.closePDF()
    }

    private func renderTextToBitmap(_ text: String, width: Int, height: Int) -> CGImage? {
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 56, nil)
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        ]
        let attrStr = CFAttributedStringCreate(nil, text as CFString, attrs as CFDictionary)!
        let line = CTLineCreateWithAttributedString(attrStr)
        ctx.textPosition = CGPoint(x: 60, y: CGFloat(height) / 2.0 - 20)
        CTLineDraw(line, ctx)
        return ctx.makeImage()
    }
}
