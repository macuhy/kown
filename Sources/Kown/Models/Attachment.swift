import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// 输入区附件：文本文件、PDF(抽出文本 + 可选原始 PDF 载荷 + Vision OCR 兜底)或图片
enum Attachment: Identifiable, Hashable, Sendable {
    case file(FilePayload)
    case pdf(PDFPayload)
    case image(ImagePayload)

    var id: UUID {
        switch self {
        case .file(let f): return f.id
        case .pdf(let p):  return p.id
        case .image(let i): return i.id
        }
    }

    var displayName: String {
        switch self {
        case .file(let f): return f.name
        case .pdf(let p):  return p.name
        case .image(let i): return i.name
        }
    }

    struct FilePayload: Identifiable, Hashable, Sendable {
        let id: UUID
        let name: String
        let content: String
        let byteCount: Int
        let url: URL
    }

    /// PDF 附件:已抽出的纯文本(含扫描页 Vision OCR 识别结果) + 页数 + 可选原始 PDF 字节。
    /// 新字段均提供默认值,保持全仓既有调用方零修改向后兼容。
    struct PDFPayload: Identifiable, Hashable, Sendable {
        let id: UUID
        let name: String
        let extractedText: String
        let pageCount: Int
        let byteCount: Int
        let url: URL
        /// 原始 PDF 字节(保留供支持原生 PDF 载荷的多模态模型或二次解析使用)。
        let rawPDFData: Data?
        /// 触发 Vision OCR 兜底识别的页数(0 表示纯文本层 PDF)。
        let ocrAppliedPages: Int

        init(
            id: UUID,
            name: String,
            extractedText: String,
            pageCount: Int,
            byteCount: Int,
            url: URL,
            rawPDFData: Data? = nil,
            ocrAppliedPages: Int = 0
        ) {
            self.id = id
            self.name = name
            self.extractedText = extractedText
            self.pageCount = pageCount
            self.byteCount = byteCount
            self.url = url
            self.rawPDFData = rawPDFData
            self.ocrAppliedPages = ocrAppliedPages
        }
    }

    struct ImagePayload: Identifiable, Hashable, Sendable {
        let id: UUID
        let name: String
        let mimeType: String
        let base64: String
        let pixelWidth: Int
        let pixelHeight: Int
        let url: URL
    }
}

/// 把附件文件读成文本（限大小）
enum AttachmentLoader {
    static let maxFileBytes = 200 * 1024 // 200KB
    static let maxOfficeFileBytes = 20 * 1024 * 1024 // 20MB(docx/pptx/xlsx/epub)
    static let maxImageBytes = 8 * 1024 * 1024 // 8MB
    static let maxPDFBytes = 10 * 1024 * 1024 // 10MB(原始 PDF 文件)
    static let maxPDFTextChars = 120 * 1024 // 抽出文本上限,超出截断避免撑爆上下文
    /// 单页文本层非空白字符数低于该阈值时,判定为扫描件/图片页并自动触发本机 Vision OCR 兜底。
    nonisolated static let scannedPageMinChars = 20

    enum LoadError: LocalizedError {
        case fileTooLarge(Int)
        case readFailed(String)
        case notText
        case imageTooLarge(Int)
        case imageDecode
        case pdfTooLarge(Int)
        case pdfEncrypted
        case pdfDecodeFailed
        case pdfNoText

        var errorDescription: String? {
            switch self {
            case .fileTooLarge(let n): return "文件超过 \(maxFileBytes / 1024)KB（实际 \(n / 1024)KB）"
            case .readFailed(let m):   return "读取失败：\(m)"
            case .notText:             return "无法解析为文本（请选 .txt/.md/.json/.docx/.pptx/.xlsx/.epub 或 PDF）"
            case .imageTooLarge(let n): return "图片超过 \(maxImageBytes / 1024 / 1024)MB（实际 \(n / 1024 / 1024)MB）"
            case .imageDecode:         return "图片解码失败"
            case .pdfTooLarge(let n):  return "PDF 超过 \(maxPDFBytes / 1024 / 1024)MB（实际 \(n / 1024 / 1024)MB）"
            case .pdfEncrypted:        return "PDF 已加密 / 受口令保护,无法读取"
            case .pdfDecodeFailed:     return "PDF 解析失败(文件可能损坏)"
            case .pdfNoText:           return "PDF 没有可抽取的文本(可能是扫描件 / 纯图片)"
            }
        }
    }

    static func loadFile(at url: URL) throws -> Attachment.FilePayload {
        let attrs = try url.resourceValues(forKeys: [.fileSizeKey])
        let size = attrs.fileSize ?? 0
        let ext = url.pathExtension.lowercased()

        // Office OOXML / EPUB 直接走纯 Swift 提取器
        if OfficeAndEPUBExtractor.supportedExtensions.contains(ext) {
            if size > maxOfficeFileBytes {
                throw LoadError.fileTooLarge(size)
            }
            let extracted: OfficeAndEPUBExtractor.ExtractedDocument
            do {
                extracted = try OfficeAndEPUBExtractor.extract(at: url)
            } catch {
                throw LoadError.readFailed(error.localizedDescription)
            }
            var content = extracted.fullText
            if content.count > maxPDFTextChars {
                content = String(content.prefix(maxPDFTextChars)) + "\n\n…(文档文本过长已截断)"
            }
            return Attachment.FilePayload(
                id: UUID(),
                name: url.lastPathComponent,
                content: content,
                byteCount: size,
                url: url
            )
        }

        if size > maxFileBytes {
            throw LoadError.fileTooLarge(size)
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw LoadError.readFailed(error.localizedDescription)
        }
        guard let content = decodeText(data) else {
            throw LoadError.notText
        }
        return Attachment.FilePayload(
            id: UUID(),
            name: url.lastPathComponent,
            content: content,
            byteCount: size,
            url: url
        )
    }

    /// 尝试多种编码把字节解成文本:UTF-8 → UTF-16 → GB18030 → ISO Latin-1(有损兜底)。
    /// 优先无损;只有都失败才用 Latin-1(永不失败,可能出现替换字符)。
    private static func decodeText(_ data: Data) -> String? {
        if let s = String(data: data, encoding: .utf8) { return s }
        if let s = String(data: data, encoding: .utf16) { return s }
        // 简体中文常见 GB18030
        let gb = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if let s = String(data: data, encoding: String.Encoding(rawValue: gb)) { return s }
        // Latin-1 不会失败(单字节全覆盖),作为最后兜底,避免直接判 notText
        return String(data: data, encoding: .isoLatin1)
    }

    // MARK: - PDF 提取与扫描件 Vision OCR 自动兜底

    /// 逐页抽取结果(供 `AttachmentLoader` 与 `DocumentIngestor` 共用)。
    struct PDFPageExtractionResult: Sendable {
        /// 与 PDF 页面一一对应的文本数组(下标 0 = 第 1 页)。
        let pageTexts: [String]
        /// 拼装好的全文。
        let fullText: String
        /// 总页数。
        let pageCount: Int
        /// 触发了 Vision OCR 并产出文字的页数。
        let ocrAppliedPages: Int
    }

    /// 逐页提取 PDF 文本:遇到无文本层或单页非空白字符极少(< `scannedPageMinChars`)的扫描页,
    /// 自动渲染页面位图并调用本机 `OCRService` 逐页识别,保留精准 1-based 页码顺序。
    nonisolated static func extractPDFPages(
        from doc: PDFDocument,
        ocrRecognizer: (@Sendable (CGImage) -> String?)? = nil
    ) -> PDFPageExtractionResult {
        let total = doc.pageCount
        var pageTexts: [String] = []
        pageTexts.reserveCapacity(total)
        var nonEmptyParts: [String] = []
        var ocrApplied = 0

        for idx in 0..<total {
            if Task.isCancelled { break }
            guard let page = doc.page(at: idx) else {
                pageTexts.append("")
                continue
            }
            let rawText = page.string ?? ""
            let rawVisibleCount = visibleCharCount(rawText)
            var finalPageText = rawText

            if rawVisibleCount < scannedPageMinChars,
               let cgImage = renderPDFPageToCGImage(page) {
                let ocrText: String?
                if let custom = ocrRecognizer {
                    ocrText = custom(cgImage)
                } else {
                    ocrText = recognizeTextSyncWithOCRService(cgImage)
                }
                if let ocrText {
                    let ocrVisible = visibleCharCount(ocrText)
                    if ocrVisible > rawVisibleCount {
                        finalPageText = ocrText
                        ocrApplied += 1
                    }
                }
            }

            let trimmed = finalPageText.trimmingCharacters(in: .whitespacesAndNewlines)
            pageTexts.append(trimmed)
            if !trimmed.isEmpty {
                nonEmptyParts.append(trimmed)
            }
        }

        return PDFPageExtractionResult(
            pageTexts: pageTexts,
            fullText: nonEmptyParts.joined(separator: "\n\n"),
            pageCount: total,
            ocrAppliedPages: ocrApplied
        )
    }

    /// 跨平台把 `PDFPage` 渲染为白底 RGB `CGImage`(不依赖 AppKit / UIKit,macOS 与 iOS 共用)。
    nonisolated static func renderPDFPageToCGImage(
        _ page: PDFPage,
        scale: CGFloat = 2.0,
        maxDimension: CGFloat = 2200
    ) -> CGImage? {
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let longest = max(bounds.width, bounds.height)
        let effectiveScale = min(scale, maxDimension / longest)
        let width = max(1, Int((bounds.width * effectiveScale).rounded()))
        let height = max(1, Int((bounds.height * effectiveScale).rounded()))

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return nil }

        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.interpolationQuality = .high
        ctx.scaleBy(x: effectiveScale, y: effectiveScale)
        ctx.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)
        page.draw(with: .mediaBox, to: ctx)
        return ctx.makeImage()
    }

    /// 同步桥接调用本机 `OCRService.recognizeText(in:)`(OCRService 在全局后台队列跑 Vision,
    /// 不依赖 MainActor,在同步加载链路与后台 Task.detached 中均不会死锁)。
    nonisolated private static func recognizeTextSyncWithOCRService(_ cgImage: CGImage) -> String? {
        final class ResultBox: @unchecked Sendable {
            var text: String?
        }
        let box = ResultBox()
        let sem = DispatchSemaphore(value: 0)
        Task.detached(priority: .userInitiated) {
            box.text = try? await OCRService.recognizeText(in: cgImage)
            sem.signal()
        }
        sem.wait()
        return box.text
    }

    nonisolated private static func visibleCharCount(_ s: String) -> Int {
        var count = 0
        for scalar in s.unicodeScalars where !CharacterSet.whitespacesAndNewlines.contains(scalar) {
            count += 1
        }
        return count
    }

    /// 用 PDFKit 抽取 PDF 全文(跨平台),扫描件 / 无文本层页面自动走本机 Vision `OCRService` 逐页识别,
    /// 并保留 `rawPDFData` 原始字节载荷,彻底消灭 `.pdfNoText` 失败。
    static func loadPDF(
        at url: URL,
        ocrRecognizer: (@Sendable (CGImage) -> String?)? = nil
    ) throws -> Attachment.PDFPayload {
        let attrs = try url.resourceValues(forKeys: [.fileSizeKey])
        let size = attrs.fileSize ?? 0
        if size > maxPDFBytes {
            throw LoadError.pdfTooLarge(size)
        }
        let rawData = try? Data(contentsOf: url)
        guard let doc = rawData.flatMap(PDFDocument.init(data:)) ?? PDFDocument(url: url) else {
            throw LoadError.pdfDecodeFailed
        }
        if doc.isLocked {
            throw LoadError.pdfEncrypted
        }

        let extracted = extractPDFPages(from: doc, ocrRecognizer: ocrRecognizer)
        var text = extracted.fullText
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            // 极端情况(全空白或纯矢量图形页 OCR 仍无文字):保留 rawPDFData 并给出清晰占位说明,不报 pdfNoText 失败。
            text = "[PDF 共 \(doc.pageCount) 页,未检测到可识别文字,已保留原始 PDF 数据载荷]"
        }
        if text.count > maxPDFTextChars {
            text = String(text.prefix(maxPDFTextChars)) + "\n\n…(PDF 文本过长已截断)"
        }
        return Attachment.PDFPayload(
            id: UUID(),
            name: url.lastPathComponent,
            extractedText: text,
            pageCount: doc.pageCount,
            byteCount: rawData?.count ?? size,
            url: url,
            rawPDFData: rawData,
            ocrAppliedPages: extracted.ocrAppliedPages
        )
    }

    /// 视觉 API 普遍接受的图片格式(Anthropic / OpenAI / Gemini)。HEIC 不在其中。
    private static let webStandardMimes: Set<String> = ["image/png", "image/jpeg", "image/gif", "image/webp"]

    /// 从任意图片 Data 构造附件,必要时把 HEIC / 非标准格式转成 JPEG。
    /// iOS 相册多为 HEIC,而 Anthropic / OpenAI / Gemini 多不收 HEIC → 统一转 JPEG。
    static func loadImageNormalized(data: Data, name: String) throws -> Attachment.ImagePayload {
        let sniffed = sniffMime(data: data)
        if let m = sniffed, webStandardMimes.contains(m) {
            return try loadImage(data: data, name: name, mime: m)
        }
        // HEIC / 未知 → 转 JPEG;转码失败就退回原样,让服务端决定。
        guard let jpeg = transcodeToJPEG(data) else {
            return try loadImage(data: data, name: name, mime: sniffed)
        }
        let base = (name as NSString).deletingPathExtension
        return try loadImage(data: jpeg, name: (base.isEmpty ? "image" : base) + ".jpg", mime: "image/jpeg")
    }

    /// 用 ImageIO 把任意图片转成 JPEG(跨平台,不依赖 UIKit / AppKit)。
    private static func transcodeToJPEG(_ data: Data, quality: CGFloat = 0.9) -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    /// 从已有 Data 直接构造图片附件(用于剪贴板 / drop / 其他非文件来源)。
    static func loadImage(data: Data, name: String, mime: String? = nil) throws -> Attachment.ImagePayload {
        if data.count > maxImageBytes {
            throw LoadError.imageTooLarge(data.count)
        }
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else {
            throw LoadError.imageDecode
        }
        let resolvedMime = mime ?? sniffMime(data: data) ?? "application/octet-stream"
        return Attachment.ImagePayload(
            id: UUID(),
            name: name,
            mimeType: resolvedMime,
            base64: data.base64EncodedString(),
            pixelWidth: w,
            pixelHeight: h,
            url: URL(fileURLWithPath: "/dev/null")  // pasted/dropped 没真实 URL
        )
    }

    /// 通过 ImageIO 读 UTI 反推 MIME。
    private static func sniffMime(data: Data) -> String? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let uti = CGImageSourceGetType(src) as String? else { return nil }
        switch uti {
        case "public.png":  return "image/png"
        case "public.jpeg": return "image/jpeg"
        case "com.compuserve.gif": return "image/gif"
        case "org.webmproject.webp": return "image/webp"
        case "public.heic": return "image/heic"
        default: return nil
        }
    }

    static func loadImage(at url: URL) throws -> Attachment.ImagePayload {
        let attrs = try url.resourceValues(forKeys: [.fileSizeKey])
        let size = attrs.fileSize ?? 0
        if size > maxImageBytes {
            throw LoadError.imageTooLarge(size)
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw LoadError.readFailed(error.localizedDescription)
        }
        // 用 ImageIO 跨平台读分辨率(无需 AppKit / UIKit)
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else {
            throw LoadError.imageDecode
        }
        let ext = url.pathExtension.lowercased()
        let mime: String
        switch ext {
        case "png":         mime = "image/png"
        case "jpg", "jpeg": mime = "image/jpeg"
        case "gif":         mime = "image/gif"
        case "webp":        mime = "image/webp"
        case "heic":        mime = "image/heic"
        default:            mime = "application/octet-stream"
        }
        let base64 = data.base64EncodedString()
        return Attachment.ImagePayload(
            id: UUID(),
            name: url.lastPathComponent,
            mimeType: mime,
            base64: base64,
            pixelWidth: w,
            pixelHeight: h,
            url: url
        )
    }
}
