import Compression
import Foundation

/// 纯 Swift 跨平台(macOS + iOS)Office OOXML(`.docx` / `.pptx` / `.xlsx`)与 `.epub` 文档提取器。
///
/// 零第三方依赖:
/// - 使用系统 `Compression` 框架(`COMPRESSION_ZLIB`,原生实现 RFC 1951 Raw DEFLATE)解包 ZIP 归档;
/// - 使用系统 `XMLParser` 解析 OOXML 与 EPUB OPF/XHTML;
/// - `.pptx` 按幻灯片顺序保留 1-based 页码;
/// - `.xlsx` 解析共享字符串表与稀疏列坐标,转换为结构化 Markdown 表格;
/// - `.epub` 按 `META-INF/container.xml` -> OPF `<spine>` 阅读顺序逐章提取纯文本。
enum OfficeAndEPUBExtractor {

    /// 支持的扩展名(小写)。
    static let supportedExtensions: Set<String> = ["docx", "pptx", "xlsx", "epub"]

    /// 提取结果:全文 + 按页/幻灯片/工作表/章节切分的文本数组(下标 0 = 第 1 页)。
    struct ExtractedDocument: Sendable, Equatable {
        let fullText: String
        let pages: [String]
        let pageCount: Int?
    }

    enum ExtractionError: LocalizedError, Sendable {
        case unsupportedFormat(String)
        case invalidArchive(String)
        case emptyContent(String)

        var errorDescription: String? {
            switch self {
            case .unsupportedFormat(let ext): return "不支持的文档格式:.\(ext)"
            case .invalidArchive(let detail): return "文档归档解析失败:\(detail)"
            case .emptyContent(let name):     return "\(name) 未能提取出有效文本"
            }
        }
    }

    // MARK: - 顶层入口

    nonisolated static func extract(at url: URL) throws -> ExtractedDocument {
        let data = try Data(contentsOf: url)
        return try extract(data: data, fileExtension: url.pathExtension, fileName: url.lastPathComponent)
    }

    nonisolated static func extract(
        data: Data,
        fileExtension: String,
        fileName: String = "document"
    ) throws -> ExtractedDocument {
        let ext = fileExtension.lowercased()
        guard supportedExtensions.contains(ext) else {
            throw ExtractionError.unsupportedFormat(ext)
        }
        let archive = try ZipArchive(data: data)
        switch ext {
        case "docx":
            return try extractDOCX(archive: archive, fileName: fileName)
        case "pptx":
            return try extractPPTX(archive: archive, fileName: fileName)
        case "xlsx":
            return try extractXLSX(archive: archive, fileName: fileName)
        case "epub":
            return try extractEPUB(archive: archive, fileName: fileName)
        default:
            throw ExtractionError.unsupportedFormat(ext)
        }
    }

    // MARK: - DOCX (`word/document.xml`)

    private nonisolated static func extractDOCX(archive: ZipArchive, fileName: String) throws -> ExtractedDocument {
        guard let xmlData = try archive.entryData(named: "word/document.xml") else {
            throw ExtractionError.invalidArchive("缺少 word/document.xml")
        }
        let parser = DOCXParserDelegate()
        let xml = XMLParser(data: xmlData)
        xml.delegate = parser
        xml.parse()

        var pages = parser.finishedPages()
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if pages.isEmpty {
            throw ExtractionError.emptyContent(fileName)
        }

        // 页眉/页脚若有补充文本,可仅在正文极短时忽略;正文已覆盖主体内容。
        let fullText = pages.joined(separator: "\n\n")
        let pageCount: Int? = pages.count > 1 ? pages.count : nil
        if pages.count == 1 {
            pages = [fullText]
        }
        return ExtractedDocument(fullText: fullText, pages: pages, pageCount: pageCount)
    }

    // MARK: - PPTX (`ppt/slides/slideN.xml`,按幻灯片保留 1-based 页码)

    private nonisolated static func extractPPTX(archive: ZipArchive, fileName: String) throws -> ExtractedDocument {
        let slideEntries: [(index: Int, path: String)] = archive.entryPaths.compactMap { path in
            guard let num = matchNumberedPath(path, prefix: "ppt/slides/slide", suffix: ".xml") else {
                return nil
            }
            return (num, path)
        }.sorted { $0.index < $1.index }

        guard !slideEntries.isEmpty else {
            throw ExtractionError.invalidArchive("缺少 ppt/slides/slide*.xml")
        }

        var pages: [String] = []
        var nonEmptyCount = 0
        for slide in slideEntries {
            guard let xmlData = try archive.entryData(named: slide.path) else {
                pages.append("")
                continue
            }
            let delegate = PPTXParserDelegate()
            let xml = XMLParser(data: xmlData)
            xml.delegate = delegate
            xml.parse()
            var text = delegate.resultText()

            // 若有演讲者备注(notesSlideN.xml),一并附在对应幻灯片末尾
            let notesPath = "ppt/notesSlides/notesSlide\(slide.index).xml"
            if let notesData = try? archive.entryData(named: notesPath) {
                let notesDel = PPTXParserDelegate()
                let notesXML = XMLParser(data: notesData)
                notesXML.delegate = notesDel
                notesXML.parse()
                let notesText = notesDel.resultText()
                if !notesText.isEmpty && notesText != String(slide.index) {
                    text += (text.isEmpty ? "" : "\n\n[备注] ") + notesText
                }
            }

            if !text.isEmpty { nonEmptyCount += 1 }
            pages.append(text)
        }

        guard nonEmptyCount > 0 else {
            throw ExtractionError.emptyContent(fileName)
        }

        let fullText = pages.enumerated()
            .filter { !$0.element.isEmpty }
            .map { "【第 \($0.offset + 1) 页幻灯片】\n\($0.element)" }
            .joined(separator: "\n\n")

        return ExtractedDocument(fullText: fullText, pages: pages, pageCount: slideEntries.count)
    }

    // MARK: - XLSX (转 Markdown 表格)

    private nonisolated static func extractXLSX(archive: ZipArchive, fileName: String) throws -> ExtractedDocument {
        // 1) 共享字符串表
        var sharedStrings: [String] = []
        if let ssData = try? archive.entryData(named: "xl/sharedStrings.xml") {
            let del = XLSXSharedStringsDelegate()
            let xml = XMLParser(data: ssData)
            xml.delegate = del
            xml.parse()
            sharedStrings = del.strings
        }

        // 2) 解析工作表名与路径映射
        var sheetSpecs: [(name: String, path: String)] = []
        if let wbData = try? archive.entryData(named: "xl/workbook.xml") {
            let wbDel = XLSXWorkbookDelegate()
            let wbXML = XMLParser(data: wbData)
            wbXML.delegate = wbDel
            wbXML.parse()

            var relsMap: [String: String] = [:]
            if let relsData = try? archive.entryData(named: "xl/_rels/workbook.xml.rels") {
                let relDel = XMLRelsDelegate()
                let relXML = XMLParser(data: relsData)
                relXML.delegate = relDel
                relXML.parse()
                relsMap = relDel.targetsByID
            }

            for (idx, sheet) in wbDel.sheets.enumerated() {
                let targetPath: String
                if let relID = sheet.relID, let rawTarget = relsMap[relID] {
                    targetPath = resolveRelativePath(baseDir: "xl", relative: rawTarget)
                } else {
                    targetPath = "xl/worksheets/sheet\(idx + 1).xml"
                }
                sheetSpecs.append((sheet.name, targetPath))
            }
        }

        if sheetSpecs.isEmpty {
            let discovered: [(index: Int, path: String)] = archive.entryPaths.compactMap { path in
                guard let num = matchNumberedPath(path, prefix: "xl/worksheets/sheet", suffix: ".xml") else {
                    return nil
                }
                return (num, path)
            }.sorted { $0.index < $1.index }
            sheetSpecs = discovered.map { ("Sheet\($0.index)", $0.path) }
        }

        guard !sheetSpecs.isEmpty else {
            throw ExtractionError.invalidArchive("缺少 xl/worksheets/sheet*.xml")
        }

        var pages: [String] = []
        var nonEmptyBlocks: [String] = []

        for spec in sheetSpecs {
            guard let sheetData = try? archive.entryData(named: spec.path) else { continue }
            let del = XLSXSheetDelegate(sharedStrings: sharedStrings)
            let xml = XMLParser(data: sheetData)
            xml.delegate = del
            xml.parse()

            let md = formatSheetAsMarkdown(name: spec.name, rows: del.rows)
            if !md.isEmpty {
                pages.append(md)
                nonEmptyBlocks.append(md)
            }
        }

        guard !nonEmptyBlocks.isEmpty else {
            throw ExtractionError.emptyContent(fileName)
        }

        return ExtractedDocument(
            fullText: nonEmptyBlocks.joined(separator: "\n\n"),
            pages: pages,
            pageCount: pages.count
        )
    }

    private nonisolated static func formatSheetAsMarkdown(name: String, rows: [[String]]) -> String {
        let trimmedRows = rows.filter { row in row.contains(where: { !$0.isEmpty }) }
        guard !trimmedRows.isEmpty else { return "" }
        let colCount = trimmedRows.map(\.count).max() ?? 0
        guard colCount > 0 else { return "" }

        func escapeCell(_ s: String) -> String {
            s.replacingOccurrences(of: "|", with: "\\|")
                .replacingOccurrences(of: "\r\n", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespaces)
        }

        func formatRow(_ row: [String]) -> String {
            var padded = row
            if padded.count < colCount {
                padded.append(contentsOf: repeatElement("", count: colCount - padded.count))
            }
            return "| " + padded.prefix(colCount).map(escapeCell).joined(separator: " | ") + " |"
        }

        var lines: [String] = ["## \(name)", ""]
        lines.append(formatRow(trimmedRows[0]))
        lines.append("| " + Array(repeating: "---", count: colCount).joined(separator: " | ") + " |")
        for row in trimmedRows.dropFirst() {
            lines.append(formatRow(row))
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - EPUB (`META-INF/container.xml` -> OPF `<spine>` -> XHTML)

    private nonisolated static func extractEPUB(archive: ZipArchive, fileName: String) throws -> ExtractedDocument {
        var chapterPaths: [String] = []

        if let containerData = try? archive.entryData(named: "META-INF/container.xml") {
            let containerDel = EPUBContainerDelegate()
            let containerXML = XMLParser(data: containerData)
            containerXML.delegate = containerDel
            containerXML.parse()

            if let opfPath = containerDel.rootfilePath,
               let opfData = try? archive.entryData(named: opfPath) {
                let opfDel = EPUBOPFDelegate()
                let opfXML = XMLParser(data: opfData)
                opfXML.delegate = opfDel
                opfXML.parse()

                let baseDir = (opfPath as NSString).deletingLastPathComponent
                for idref in opfDel.spineItemRefs {
                    guard let href = opfDel.manifestByID[idref] else { continue }
                    let decodedHref = href.removingPercentEncoding ?? href
                    let fullPath = resolveRelativePath(baseDir: baseDir, relative: decodedHref)
                    chapterPaths.append(fullPath)
                }
            }
        }

        if chapterPaths.isEmpty {
            chapterPaths = archive.entryPaths
                .filter { path in
                    let lower = path.lowercased()
                    return (lower.hasSuffix(".xhtml") || lower.hasSuffix(".html") || lower.hasSuffix(".htm"))
                        && !lower.contains("nav.") && !lower.contains("toc.")
                }
                .sorted()
        }

        var pages: [String] = []
        for path in chapterPaths {
            guard let htmlData = try? archive.entryData(named: path) else { continue }
            let html = String(data: htmlData, encoding: .utf8)
                ?? String(data: htmlData, encoding: .utf16)
                ?? String(decoding: htmlData, as: UTF8.self)
            let cleaned = stripXHTMLToText(html)
            if !cleaned.isEmpty {
                pages.append(cleaned)
            }
        }

        guard !pages.isEmpty else {
            throw ExtractionError.emptyContent(fileName)
        }

        return ExtractedDocument(
            fullText: pages.joined(separator: "\n\n"),
            pages: pages,
            pageCount: pages.count
        )
    }

    /// 把 EPUB 的 XHTML/HTML 章节清理为保留段落/标题换行的纯文本。
    nonisolated static func stripXHTMLToText(_ html: String) -> String {
        var s = html
        // 移除 head / script / style 块
        for tag in ["head", "script", "style"] {
            if let regex = try? NSRegularExpression(
                pattern: "<\(tag)\\b[^>]*>[\\s\\S]*?</\(tag)>",
                options: [.caseInsensitive]
            ) {
                s = regex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: " ")
            }
        }
        // 块级标签转为换行
        if let blockRegex = try? NSRegularExpression(
            pattern: "</?(p|div|br|h[1-6]|li|tr|blockquote|section|article|hr)\\b[^>]*>",
            options: [.caseInsensitive]
        ) {
            s = blockRegex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "\n")
        }
        // 移除剩余标签
        if let tagRegex = try? NSRegularExpression(pattern: "<[^>]+>", options: []) {
            s = tagRegex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
        }
        s = decodeXMLEntities(s)
        // 折叠多余空行与行内空白
        let lines = s
            .components(separatedBy: .newlines)
            .map { $0.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.joined(separator: "\n")
    }

    private nonisolated static func decodeXMLEntities(_ input: String) -> String {
        var s = input
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")

        // 解码数字字符引用 &#xHHHH; / &#DDDD;
        guard let regex = try? NSRegularExpression(pattern: "&#(x[0-9a-fA-F]+|[0-9]+);", options: []) else {
            return s
        }
        let matches = regex.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed()
        for m in matches {
            guard let fullRange = Range(m.range, in: s),
                  let codeRange = Range(m.range(at: 1), in: s) else { continue }
            let codeStr = String(s[codeRange])
            let value: UInt32?
            if codeStr.hasPrefix("x") || codeStr.hasPrefix("X") {
                value = UInt32(codeStr.dropFirst(), radix: 16)
            } else {
                value = UInt32(codeStr, radix: 10)
            }
            if let v = value, let scalar = Unicode.Scalar(v) {
                s.replaceSubrange(fullRange, with: String(scalar))
            }
        }
        return s
    }

    // MARK: - 路径辅助

    private nonisolated static func matchNumberedPath(_ path: String, prefix: String, suffix: String) -> Int? {
        guard path.hasPrefix(prefix), path.hasSuffix(suffix) else { return nil }
        let start = path.index(path.startIndex, offsetBy: prefix.count)
        let end = path.index(path.endIndex, offsetBy: -suffix.count)
        guard start < end else { return nil }
        return Int(path[start..<end])
    }

    private nonisolated static func resolveRelativePath(baseDir: String, relative: String) -> String {
        let rel = relative.hasPrefix("/") ? String(relative.dropFirst()) : relative
        if relative.hasPrefix("/") || baseDir.isEmpty {
            return normalizePath(rel)
        }
        return normalizePath(baseDir + "/" + rel)
    }

    private nonisolated static func normalizePath(_ path: String) -> String {
        var stack: [String] = []
        for comp in path.split(separator: "/") {
            let s = String(comp)
            if s == "." || s.isEmpty { continue }
            if s == ".." {
                if !stack.isEmpty { stack.removeLast() }
            } else {
                stack.append(s)
            }
        }
        return stack.joined(separator: "/")
    }

    // MARK: - 纯 Swift ZIP 读写器(零第三方依赖,基于系统 Compression)

    struct ZipArchive: Sendable {
        struct Entry: Sendable {
            let path: String
            let compressionMethod: UInt16
            let compressedSize: Int
            let uncompressedSize: Int
            let localHeaderOffset: Int
        }

        private let data: Data
        private let entriesByPath: [String: Entry]
        let entryPaths: [String]

        init(data: Data) throws {
            self.data = data
            guard data.count >= 22 else {
                throw ExtractionError.invalidArchive("ZIP 文件过短")
            }

            // 1) 逆向查找 End of Central Directory (0x06054b50)
            let maxSearch = min(data.count, 65557)
            var eocdOffset: Int?
            var pos = data.count - 22
            let minPos = data.count - maxSearch
            while pos >= minPos {
                if data.readUInt32LE(at: pos) == 0x06054b50 {
                    eocdOffset = pos
                    break
                }
                pos -= 1
            }
            guard let eocd = eocdOffset else {
                throw ExtractionError.invalidArchive("找不到 ZIP 中央目录尾记录(EOCD)")
            }

            let entryCount = Int(data.readUInt16LE(at: eocd + 10))
            let cdSize = Int(data.readUInt32LE(at: eocd + 12))
            let cdOffset = Int(data.readUInt32LE(at: eocd + 16))
            guard cdOffset >= 0, cdOffset + cdSize <= data.count else {
                throw ExtractionError.invalidArchive("ZIP 中央目录偏移越界")
            }

            // 2) 解析中央目录各条目
            var map: [String: Entry] = [:]
            var paths: [String] = []
            var cursor = cdOffset
            for _ in 0..<entryCount {
                guard cursor + 46 <= data.count,
                      data.readUInt32LE(at: cursor) == 0x02014b50 else { break }
                let method = data.readUInt16LE(at: cursor + 10)
                let compSize = Int(data.readUInt32LE(at: cursor + 20))
                let uncompSize = Int(data.readUInt32LE(at: cursor + 24))
                let nameLen = Int(data.readUInt16LE(at: cursor + 28))
                let extraLen = Int(data.readUInt16LE(at: cursor + 30))
                let commentLen = Int(data.readUInt16LE(at: cursor + 32))
                let localOffset = Int(data.readUInt32LE(at: cursor + 42))

                let nameStart = cursor + 46
                let nameEnd = nameStart + nameLen
                guard nameEnd <= data.count else { break }
                let nameData = data.subdata(in: nameStart..<nameEnd)
                let rawPath = String(data: nameData, encoding: .utf8)
                    ?? String(decoding: nameData, as: UTF8.self)
                let normPath = rawPath.replacingOccurrences(of: "\\", with: "/")

                let entry = Entry(
                    path: normPath,
                    compressionMethod: method,
                    compressedSize: compSize,
                    uncompressedSize: uncompSize,
                    localHeaderOffset: localOffset
                )
                map[normPath] = entry
                paths.append(normPath)
                cursor = nameEnd + extraLen + commentLen
            }

            self.entriesByPath = map
            self.entryPaths = paths
        }

        func entryData(named path: String) throws -> Data? {
            let entry: Entry?
            if let exact = entriesByPath[path] {
                entry = exact
            } else {
                let lower = path.lowercased()
                entry = entriesByPath.first { $0.key.lowercased() == lower }?.value
            }
            guard let entry else { return nil }

            let lfh = entry.localHeaderOffset
            guard lfh + 30 <= data.count,
                  data.readUInt32LE(at: lfh) == 0x04034b50 else {
                throw ExtractionError.invalidArchive("无效的本地文件头: \(entry.path)")
            }
            let localNameLen = Int(data.readUInt16LE(at: lfh + 26))
            let localExtraLen = Int(data.readUInt16LE(at: lfh + 28))
            let payloadStart = lfh + 30 + localNameLen + localExtraLen
            let payloadEnd = payloadStart + entry.compressedSize
            guard payloadStart >= 0, payloadEnd <= data.count else {
                throw ExtractionError.invalidArchive("ZIP 条目数据越界: \(entry.path)")
            }

            let compressed = data.subdata(in: payloadStart..<payloadEnd)
            switch entry.compressionMethod {
            case 0:
                return compressed
            case 8:
                return try Self.inflateRawDeflate(compressed, expectedSize: entry.uncompressedSize)
            default:
                throw ExtractionError.invalidArchive("不支持的 ZIP 压缩方式(\(entry.compressionMethod)): \(entry.path)")
            }
        }

        /// 使用系统 `Compression` 框架的 `COMPRESSION_ZLIB` 解压 RFC 1951 Raw DEFLATE 数据流。
        nonisolated static func inflateRawDeflate(_ compressed: Data, expectedSize: Int = 0) throws -> Data {
            if compressed.isEmpty { return Data() }
            var stream = compression_stream(
                dst_ptr: UnsafeMutablePointer<UInt8>.allocate(capacity: 1),
                dst_size: 0,
                src_ptr: UnsafePointer<UInt8>(bitPattern: 1)!,
                src_size: 0,
                state: nil
            )
            let dummyDst = stream.dst_ptr
            defer { dummyDst.deallocate() }

            let initStatus = compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB)
            guard initStatus == COMPRESSION_STATUS_OK else {
                throw ExtractionError.invalidArchive("初始化 DEFLATE 解压器失败")
            }
            defer { compression_stream_destroy(&stream) }

            let chunkSize = max(16 * 1024, min(expectedSize + 64, 256 * 1024))
            let dstBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
            defer { dstBuffer.deallocate() }

            var output = Data()
            if expectedSize > 0 { output.reserveCapacity(min(expectedSize, 8 * 1024 * 1024)) }

            let decodeOK: Bool = compressed.withUnsafeBytes { rawBuf in
                guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return false }
                stream.src_ptr = base
                stream.src_size = compressed.count

                while true {
                    stream.dst_ptr = dstBuffer
                    stream.dst_size = chunkSize
                    let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                    let produced = chunkSize - stream.dst_size
                    if produced > 0 {
                        output.append(dstBuffer, count: produced)
                    }
                    switch status {
                    case COMPRESSION_STATUS_END:
                        return true
                    case COMPRESSION_STATUS_OK:
                        if produced == 0 && stream.src_size == 0 {
                            return true
                        }
                        continue
                    default:
                        return false
                    }
                }
            }
            guard decodeOK else {
                throw ExtractionError.invalidArchive("DEFLATE 流解压损坏")
            }
            return output
        }

        /// 使用系统 `Compression` 框架做 Raw DEFLATE 压缩(供内存归档构造与测试使用)。
        nonisolated static func deflateRaw(_ input: Data) -> Data? {
            if input.isEmpty { return Data() }
            let dstCap = max(64, input.count + 128)
            let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: dstCap)
            defer { dst.deallocate() }
            let encodedCount: Int = input.withUnsafeBytes { rawBuf in
                guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_encode_buffer(dst, dstCap, base, input.count, nil, COMPRESSION_ZLIB)
            }
            guard encodedCount > 0 else { return nil }
            return Data(bytes: dst, count: encodedCount)
        }

        /// 纯 Swift 在内存中构造标准 ZIP 归档(支持 stored 或 Raw DEFLATE 压缩),用于单测与归档生成。
        nonisolated static func create(
            entries: [(path: String, data: Data)],
            compress: Bool = true
        ) -> Data {
            var archive = Data()
            var centralDir = Data()

            for entry in entries {
                let nameData = Data(entry.path.utf8)
                let crc = crc32(entry.data)
                let localHeaderOffset = UInt32(archive.count)

                let method: UInt16
                let payload: Data
                if compress, let deflated = deflateRaw(entry.data), deflated.count < entry.data.count {
                    method = 8
                    payload = deflated
                } else {
                    method = 0
                    payload = entry.data
                }

                // Local File Header
                archive.appendUInt32LE(0x04034b50)
                archive.appendUInt16LE(20) // version needed
                archive.appendUInt16LE(0)  // flags
                archive.appendUInt16LE(method)
                archive.appendUInt16LE(0)  // mod time
                archive.appendUInt16LE(0)  // mod date
                archive.appendUInt32LE(crc)
                archive.appendUInt32LE(UInt32(payload.count))
                archive.appendUInt32LE(UInt32(entry.data.count))
                archive.appendUInt16LE(UInt16(nameData.count))
                archive.appendUInt16LE(0)  // extra len
                archive.append(nameData)
                archive.append(payload)

                // Central Directory Header
                centralDir.appendUInt32LE(0x02014b50)
                centralDir.appendUInt16LE(20) // version made by
                centralDir.appendUInt16LE(20) // version needed
                centralDir.appendUInt16LE(0)  // flags
                centralDir.appendUInt16LE(method)
                centralDir.appendUInt16LE(0)  // mod time
                centralDir.appendUInt16LE(0)  // mod date
                centralDir.appendUInt32LE(crc)
                centralDir.appendUInt32LE(UInt32(payload.count))
                centralDir.appendUInt32LE(UInt32(entry.data.count))
                centralDir.appendUInt16LE(UInt16(nameData.count))
                centralDir.appendUInt16LE(0)  // extra len
                centralDir.appendUInt16LE(0)  // comment len
                centralDir.appendUInt16LE(0)  // disk start
                centralDir.appendUInt16LE(0)  // internal attrs
                centralDir.appendUInt32LE(0)  // external attrs
                centralDir.appendUInt32LE(localHeaderOffset)
                centralDir.append(nameData)
            }

            let cdOffset = UInt32(archive.count)
            archive.append(centralDir)

            // End of Central Directory
            archive.appendUInt32LE(0x06054b50)
            archive.appendUInt16LE(0)
            archive.appendUInt16LE(0)
            archive.appendUInt16LE(UInt16(entries.count))
            archive.appendUInt16LE(UInt16(entries.count))
            archive.appendUInt32LE(UInt32(centralDir.count))
            archive.appendUInt32LE(cdOffset)
            archive.appendUInt16LE(0)

            return archive
        }

        private nonisolated static func crc32(_ data: Data) -> UInt32 {
            var crc: UInt32 = 0xFFFF_FFFF
            for byte in data {
                crc ^= UInt32(byte)
                for _ in 0..<8 {
                    if (crc & 1) != 0 {
                        crc = (crc >> 1) ^ 0xEDB8_8320
                    } else {
                        crc >>= 1
                    }
                }
            }
            return ~crc
        }
    }
}

// MARK: - XML Parser Delegates (内部同步解析,无跨隔离共享)

private final class DOCXParserDelegate: NSObject, XMLParserDelegate {
    private var pages: [String] = []
    private var currentPage = ""
    private var currentParagraph = ""
    private var inText = false
    private var inTableCell = false
    private var cellSegments: [String] = []
    private var currentCellText = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = localName(elementName)
        switch local {
        case "t":
            inText = true
        case "tab":
            appendRun("\t")
        case "br":
            if attributeDict["w:type"] == "page" || attributeDict["type"] == "page" {
                flushParagraph()
                flushPage()
            } else {
                appendRun("\n")
            }
        case "lastRenderedPageBreak":
            flushParagraph()
            flushPage()
        case "cr":
            appendRun("\n")
        case "tr":
            cellSegments = []
        case "tc":
            inTableCell = true
            currentCellText = ""
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inText else { return }
        appendRun(string)
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let local = localName(elementName)
        switch local {
        case "t":
            inText = false
        case "p":
            if inTableCell {
                let t = currentParagraph.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty {
                    if !currentCellText.isEmpty { currentCellText += " " }
                    currentCellText += t
                }
                currentParagraph = ""
            } else {
                flushParagraph()
            }
        case "tc":
            inTableCell = false
            cellSegments.append(currentCellText.trimmingCharacters(in: .whitespacesAndNewlines))
            currentCellText = ""
        case "tr":
            let nonEmpty = cellSegments.contains { !$0.isEmpty }
            if nonEmpty {
                let row = "| " + cellSegments.joined(separator: " | ") + " |"
                if !currentPage.isEmpty { currentPage += "\n" }
                currentPage += row
            }
            cellSegments = []
        default:
            break
        }
    }

    func finishedPages() -> [String] {
        flushParagraph()
        flushPage()
        return pages
    }

    private func appendRun(_ s: String) {
        currentParagraph += s
    }

    private func flushParagraph() {
        let trimmed = currentParagraph.trimmingCharacters(in: .whitespacesAndNewlines)
        currentParagraph = ""
        guard !trimmed.isEmpty else { return }
        if !currentPage.isEmpty { currentPage += "\n" }
        currentPage += trimmed
    }

    private func flushPage() {
        let trimmed = currentPage.trimmingCharacters(in: .whitespacesAndNewlines)
        currentPage = ""
        if !trimmed.isEmpty { pages.append(trimmed) }
    }
}

private final class PPTXParserDelegate: NSObject, XMLParserDelegate {
    private var lines: [String] = []
    private var currentParagraph = ""
    private var inText = false
    private var inTableCell = false
    private var rowCells: [String] = []
    private var cellBuf = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        switch localName(elementName) {
        case "t":
            inText = true
        case "br":
            currentParagraph += "\n"
        case "tr":
            rowCells = []
        case "tc":
            inTableCell = true
            cellBuf = ""
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inText else { return }
        currentParagraph += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        switch localName(elementName) {
        case "t":
            inText = false
        case "p":
            let trimmed = currentParagraph.trimmingCharacters(in: .whitespacesAndNewlines)
            currentParagraph = ""
            if inTableCell {
                if !trimmed.isEmpty {
                    cellBuf += (cellBuf.isEmpty ? "" : " ") + trimmed
                }
            } else if !trimmed.isEmpty {
                lines.append(trimmed)
            }
        case "tc":
            inTableCell = false
            rowCells.append(cellBuf.trimmingCharacters(in: .whitespacesAndNewlines))
            cellBuf = ""
        case "tr":
            if rowCells.contains(where: { !$0.isEmpty }) {
                lines.append("| " + rowCells.joined(separator: " | ") + " |")
            }
            rowCells = []
        default:
            break
        }
    }

    func resultText() -> String {
        let tail = currentParagraph.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { lines.append(tail) }
        return lines.joined(separator: "\n")
    }
}

private final class XLSXSharedStringsDelegate: NSObject, XMLParserDelegate {
    var strings: [String] = []
    private var inSI = false
    private var inT = false
    private var current = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        switch localName(elementName) {
        case "si":
            inSI = true
            current = ""
        case "t":
            if inSI { inT = true }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inSI && inT { current += string }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        switch localName(elementName) {
        case "t":
            inT = false
        case "si":
            inSI = false
            strings.append(current)
            current = ""
        default:
            break
        }
    }
}

private final class XLSXWorkbookDelegate: NSObject, XMLParserDelegate {
    struct SheetInfo {
        let name: String
        let relID: String?
    }
    var sheets: [SheetInfo] = []

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        guard localName(elementName) == "sheet" else { return }
        let name = attributeDict["name"] ?? "Sheet\(sheets.count + 1)"
        let relID = attributeDict["r:id"] ?? attributeDict["id"]
        sheets.append(SheetInfo(name: name, relID: relID))
    }
}

private final class XMLRelsDelegate: NSObject, XMLParserDelegate {
    var targetsByID: [String: String] = [:]

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        guard localName(elementName) == "Relationship",
              let id = attributeDict["Id"],
              let target = attributeDict["Target"] else { return }
        targetsByID[id] = target
    }
}

private final class XLSXSheetDelegate: NSObject, XMLParserDelegate {
    private let sharedStrings: [String]
    var rows: [[String]] = []

    private var currentRowCells: [Int: String] = [:]
    private var nextFallbackCol = 0
    private var currentCellCol = 0
    private var currentCellType = ""
    private var inValue = false
    private var inInlineText = false
    private var valueBuf = ""

    init(sharedStrings: [String]) {
        self.sharedStrings = sharedStrings
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        switch localName(elementName) {
        case "row":
            currentRowCells = [:]
            nextFallbackCol = 0
        case "c":
            currentCellType = attributeDict["t"] ?? ""
            if let ref = attributeDict["r"], let col = Self.columnIndex(fromCellRef: ref) {
                currentCellCol = col
                nextFallbackCol = col + 1
            } else {
                currentCellCol = nextFallbackCol
                nextFallbackCol += 1
            }
            valueBuf = ""
        case "v":
            inValue = true
            valueBuf = ""
        case "t":
            if currentCellType == "inlineStr" {
                inInlineText = true
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inValue || inInlineText {
            valueBuf += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        switch localName(elementName) {
        case "v":
            inValue = false
        case "t":
            inInlineText = false
        case "c":
            let resolved: String
            switch currentCellType {
            case "s":
                if let idx = Int(valueBuf.trimmingCharacters(in: .whitespacesAndNewlines)),
                   sharedStrings.indices.contains(idx) {
                    resolved = sharedStrings[idx]
                } else {
                    resolved = ""
                }
            case "b":
                resolved = valueBuf.trimmingCharacters(in: .whitespacesAndNewlines) == "1" ? "TRUE" : "FALSE"
            default:
                resolved = valueBuf.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if !resolved.isEmpty {
                currentRowCells[currentCellCol] = resolved
            }
            valueBuf = ""
        case "row":
            guard let maxCol = currentRowCells.keys.max() else { return }
            var row = Array(repeating: "", count: maxCol + 1)
            for (col, val) in currentRowCells {
                row[col] = val
            }
            rows.append(row)
        default:
            break
        }
    }

    private static func columnIndex(fromCellRef ref: String) -> Int? {
        var col = 0
        var sawLetter = false
        for scalar in ref.uppercased().unicodeScalars {
            if scalar.value >= 65 && scalar.value <= 90 {
                sawLetter = true
                col = col * 26 + Int(scalar.value - 64)
            } else {
                break
            }
        }
        return sawLetter ? (col - 1) : nil
    }
}

private final class EPUBContainerDelegate: NSObject, XMLParserDelegate {
    var rootfilePath: String?

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        guard localName(elementName) == "rootfile",
              rootfilePath == nil,
              let fullPath = attributeDict["full-path"] else { return }
        rootfilePath = fullPath
    }
}

private final class EPUBOPFDelegate: NSObject, XMLParserDelegate {
    var manifestByID: [String: String] = [:]
    var spineItemRefs: [String] = []

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        switch localName(elementName) {
        case "item":
            if let id = attributeDict["id"], let href = attributeDict["href"] {
                manifestByID[id] = href
            }
        case "itemref":
            if let idref = attributeDict["idref"] {
                spineItemRefs.append(idref)
            }
        default:
            break
        }
    }
}

private nonisolated func localName(_ elementName: String) -> String {
    if let colon = elementName.lastIndex(of: ":") {
        return String(elementName[elementName.index(after: colon)...])
    }
    return elementName
}

// MARK: - Little-Endian 字节读写辅助

private extension Data {
    nonisolated func readUInt16LE(at offset: Int) -> UInt16 {
        UInt16(self[offset]) | (UInt16(self[offset + 1]) << 8)
    }

    nonisolated func readUInt32LE(at offset: Int) -> UInt32 {
        UInt32(self[offset])
            | (UInt32(self[offset + 1]) << 8)
            | (UInt32(self[offset + 2]) << 16)
            | (UInt32(self[offset + 3]) << 24)
    }

    nonisolated mutating func appendUInt16LE(_ v: UInt16) {
        append(UInt8(v & 0xFF))
        append(UInt8((v >> 8) & 0xFF))
    }

    nonisolated mutating func appendUInt32LE(_ v: UInt32) {
        append(UInt8(v & 0xFF))
        append(UInt8((v >> 8) & 0xFF))
        append(UInt8((v >> 16) & 0xFF))
        append(UInt8((v >> 24) & 0xFF))
    }
}
