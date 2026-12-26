import Foundation
import CoreGraphics
import CoreText
#if canImport(WebKit)
import WebKit
#endif
#if os(macOS)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

enum DeliverableExportError: Error, LocalizedError {
    case unsupported
    case pdfContextFailed

    var errorDescription: String? {
        switch self {
        case .unsupported: return "该交付物格式暂不支持文件导出"
        case .pdfContextFailed: return "PDF 生成失败"
        }
    }
}

/// 把交付物导出为真实文件。
/// - DOCX / PPTX 使用无压缩 ZIP + 结构化多版式 OOXML 包（16:9 宽屏，支持封面/双栏/指标卡/要点/行动收尾）
/// - PDF 使用中文富文本排版（PingFang SC 字体层级、页眉页脚与页码、HTML 结构化剥离），并提供 `renderHTMLToPDF` 供 WebKit 渲染打印。
enum DeliverableFileExporter {
    static func data(for deliverable: Deliverable) throws -> Data {
        switch deliverable.kind {
        case .markdown, .pdfOutline, .pptOutline:
            return Data(deliverable.content.utf8)
        case .html, .webpage:
            return Data(DeliverableStudioService.publishableHTML(for: deliverable).utf8)
        case .docx:
            return try makeDOCX(deliverable)
        case .pptx:
            return try makePPTX(deliverable)
        case .pdf:
            return try makePDF(deliverable)
        }
    }

    static func write(_ deliverable: Deliverable, to url: URL) throws {
        try data(for: deliverable).write(to: url, options: .atomic)
    }

    /// 将完整 HTML 字符串通过 WebKit 渲染打印为 PDF（macOS / iOS UI 场景可选用，失败自动回退 CoreText 中文富文本 PDF）。
    #if canImport(WebKit)
    @MainActor
    static func renderHTMLToPDF(
        _ html: String,
        fallbackDeliverable: Deliverable? = nil
    ) async throws -> Data {
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 595, height: 842))
        let loader = HTMLPDFNavigationDelegate()
        webView.navigationDelegate = loader
        do {
            try await loader.load(html: html, in: webView)
            let config = WKPDFConfiguration()
            config.rect = CGRect(x: 0, y: 0, width: 595, height: 842)
            return try await webView.pdf(configuration: config)
        } catch {
            if let fallbackDeliverable {
                return try makePDF(fallbackDeliverable)
            }
            throw error
        }
    }
    #endif
}

#if canImport(WebKit)
@MainActor
private final class HTMLPDFNavigationDelegate: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Void, Error>?

    func load(html: String, in webView: WKWebView) async throws {
        try await withCheckedThrowingContinuation { cont in
            self.continuation = cont
            webView.loadHTMLString(html, baseURL: nil)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        continuation?.resume(returning: ())
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }
}
#endif

private extension DeliverableFileExporter {
    static func makeDOCX(_ deliverable: Deliverable) throws -> Data {
        let paragraphs = lines(deliverable.content).map(docxParagraph).joined()
        let document = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>
        \(paragraphs)
        <w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440"/></w:sectPr>
        </w:body></w:document>
        """
        return ZipArchive.make(entries: [
            ("[Content_Types].xml", """
            <?xml version="1.0" encoding="UTF-8"?>
            <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
              <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
              <Default Extension="xml" ContentType="application/xml"/>
              <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
              <Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>
              <Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>
            </Types>
            """),
            ("_rels/.rels", """
            <?xml version="1.0" encoding="UTF-8"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
              <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
              <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>
              <Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>
            </Relationships>
            """),
            ("word/document.xml", document),
            ("docProps/core.xml", coreProperties(deliverable)),
            ("docProps/app.xml", appProperties(app: "Kown"))
        ])
    }

    static func docxParagraph(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "<w:p/>" }
        let headingLevel: String?
        let text: String
        if trimmed.hasPrefix("### ") {
            headingLevel = "3"; text = String(trimmed.dropFirst(4))
        } else if trimmed.hasPrefix("## ") {
            headingLevel = "2"; text = String(trimmed.dropFirst(3))
        } else if trimmed.hasPrefix("# ") {
            headingLevel = "1"; text = String(trimmed.dropFirst(2))
        } else {
            headingLevel = nil; text = trimmed
        }
        let style = headingLevel.map { "<w:pPr><w:pStyle w:val=\"Heading\($0)\"/></w:pPr>" } ?? ""
        return "<w:p>\(style)<w:r><w:t xml:space=\"preserve\">\(xml(text))</w:t></w:r></w:p>"
    }

    static func makePPTX(_ deliverable: Deliverable) throws -> Data {
        let slides = DeliverableStudioService.parseSlides(from: deliverable)
        let effectiveSlides = slides.isEmpty
            ? [DeliverableStudioService.SlideCard(index: 1, title: deliverable.title, subtitle: deliverable.summary, layout: .cover)]
            : slides

        var entries: [(String, String)] = [
            ("[Content_Types].xml", pptContentTypes(slideCount: effectiveSlides.count)),
            ("_rels/.rels", """
            <?xml version="1.0" encoding="UTF-8"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
              <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="ppt/presentation.xml"/>
              <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>
              <Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>
            </Relationships>
            """),
            ("ppt/presentation.xml", pptPresentation(slideCount: effectiveSlides.count)),
            ("ppt/_rels/presentation.xml.rels", pptPresentationRels(slideCount: effectiveSlides.count)),
            ("docProps/core.xml", coreProperties(deliverable)),
            ("docProps/app.xml", appProperties(app: "Kown"))
        ]
        for (idx, slide) in effectiveSlides.enumerated() {
            entries.append(("ppt/slides/slide\(idx + 1).xml", pptStructuredSlide(slide, total: effectiveSlides.count)))
        }
        return ZipArchive.make(entries: entries)
    }

    static func makePDF(_ deliverable: Deliverable) throws -> Data {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { throw DeliverableExportError.pdfContextFailed }
        // 标准 A4 尺寸（595 x 842 pt）。
        var mediaBox = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw DeliverableExportError.pdfContextFailed
        }

        let attributed = buildRichPDFAttributedString(for: deliverable)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        var range = CFRange(location: 0, length: 0)
        var pageNumber = 0

        let marginX: CGFloat = 52
        let topMargin: CGFloat = 58
        let bottomMargin: CGFloat = 54
        let contentWidth = mediaBox.width - marginX * 2

        repeat {
            pageNumber += 1
            ctx.beginPDFPage(nil)

            // 页面背景（极浅暖纸色，提升阅读质感）与顶部装饰色条。
            ctx.saveGState()
            ctx.setFillColor(CGColor(red: 0.992, green: 0.988, blue: 0.978, alpha: 1.0))
            ctx.fill(mediaBox)
            ctx.setFillColor(CGColor(red: 0.08, green: 0.52, blue: 0.47, alpha: 1.0))
            ctx.fill(CGRect(x: 0, y: mediaBox.height - 6, width: mediaBox.width, height: 6))
            ctx.restoreGState()

            // 页眉（第 2 页起显示文档标题）与页脚（页码 + Kown 标识）。
            drawPageChrome(
                in: ctx,
                mediaBox: mediaBox,
                title: deliverable.title,
                pageNumber: pageNumber,
                marginX: marginX
            )

            // 正文排版框（CoreText 默认左下角原点，无需翻转坐标系，保证中文与行距清晰精准）。
            ctx.textMatrix = .identity
            let bodyRect = CGRect(
                x: marginX,
                y: bottomMargin,
                width: contentWidth,
                height: mediaBox.height - topMargin - bottomMargin
            )
            let path = CGMutablePath()
            path.addRect(bodyRect)
            let frame = CTFramesetterCreateFrame(framesetter, range, path, nil)
            CTFrameDraw(frame, ctx)
            let visible = CTFrameGetVisibleStringRange(frame)
            ctx.endPDFPage()
            if visible.length == 0 { break }
            range.location += visible.length
        } while range.location < attributed.length && pageNumber < 200

        ctx.closePDF()
        return data as Data
    }

    /// 构建中文友好的富文本（PingFang SC 字体层级 + 段落间距 + 标题配色）。
    static func buildRichPDFAttributedString(for deliverable: Deliverable) -> NSAttributedString {
        let bodyFont = makeCJKFont(size: 10.5, weight: .regular)
        let boldFont = makeCJKFont(size: 10.5, weight: .semibold)
        let h1Font = makeCJKFont(size: 20, weight: .bold)
        let h2Font = makeCJKFont(size: 14.5, weight: .semibold)
        let h3Font = makeCJKFont(size: 12, weight: .semibold)
        let metaFont = makeCJKFont(size: 9, weight: .regular)

        let inkColor = CGColor(red: 0.13, green: 0.14, blue: 0.16, alpha: 1)
        let accentColor = CGColor(red: 0.08, green: 0.45, blue: 0.42, alpha: 1)
        let mutedColor = CGColor(red: 0.42, green: 0.45, blue: 0.49, alpha: 1)

        let output = NSMutableAttributedString()

        func appendParagraph(_ text: String, font: CTFont, color: CGColor, lineSpacing: CGFloat = 5, spaceBefore: CGFloat = 0, spaceAfter: CGFloat = 6, headIndent: CGFloat = 0) {
            let values: [CGFloat] = [lineSpacing, spaceBefore, spaceAfter, headIndent, headIndent]
            let style: CTParagraphStyle = values.withUnsafeBufferPointer { buf in
                let base = buf.baseAddress!
                let size = MemoryLayout<CGFloat>.size
                let settings: [CTParagraphStyleSetting] = [
                    CTParagraphStyleSetting(spec: .lineSpacingAdjustment, valueSize: size, value: base.advanced(by: 0)),
                    CTParagraphStyleSetting(spec: .paragraphSpacingBefore, valueSize: size, value: base.advanced(by: 1)),
                    CTParagraphStyleSetting(spec: .paragraphSpacing, valueSize: size, value: base.advanced(by: 2)),
                    CTParagraphStyleSetting(spec: .firstLineHeadIndent, valueSize: size, value: base.advanced(by: 3)),
                    CTParagraphStyleSetting(spec: .headIndent, valueSize: size, value: base.advanced(by: 4))
                ]
                return CTParagraphStyleCreate(settings, settings.count)
            }
            let attrs: [NSAttributedString.Key: Any] = [
                kCTFontAttributeName as NSAttributedString.Key: font,
                kCTForegroundColorAttributeName as NSAttributedString.Key: color,
                kCTParagraphStyleAttributeName as NSAttributedString.Key: style
            ]
            output.append(NSAttributedString(string: text + "\n", attributes: attrs))
        }

        // 文档抬头
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "yyyy-MM-dd HH:mm"
        appendParagraph("\(deliverable.sourceKind.displayName) · \(deliverable.kind.displayName) · \(df.string(from: deliverable.createdAt))", font: metaFont, color: accentColor, lineSpacing: 3, spaceAfter: 4)
        appendParagraph(deliverable.title, font: h1Font, color: inkColor, lineSpacing: 4, spaceAfter: 8)
        if !deliverable.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            appendParagraph("摘要：\(deliverable.summary)", font: boldFont, color: mutedColor, lineSpacing: 4.5, spaceAfter: 12)
        }

        let normalizedSource = extractReadableTextForPDF(deliverable.content)
        for rawLine in lines(normalizedSource) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            if trimmed.hasPrefix("# ") {
                let heading = String(trimmed.dropFirst(2))
                if heading == deliverable.title { continue }
                appendParagraph(heading, font: h1Font, color: inkColor, lineSpacing: 4, spaceBefore: 10, spaceAfter: 6)
            } else if trimmed.hasPrefix("## ") {
                appendParagraph(String(trimmed.dropFirst(3)), font: h2Font, color: accentColor, lineSpacing: 4, spaceBefore: 10, spaceAfter: 5)
            } else if trimmed.hasPrefix("### ") {
                appendParagraph(String(trimmed.dropFirst(4)), font: h3Font, color: inkColor, lineSpacing: 4, spaceBefore: 7, spaceAfter: 4)
            } else if trimmed.hasPrefix("> ") {
                appendParagraph(plain(String(trimmed.dropFirst(2))), font: metaFont, color: mutedColor, lineSpacing: 4, spaceAfter: 6, headIndent: 12)
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                appendParagraph("•  " + plain(String(trimmed.dropFirst(2))), font: bodyFont, color: inkColor, lineSpacing: 4.5, spaceAfter: 4, headIndent: 14)
            } else {
                appendParagraph(plain(trimmed), font: bodyFont, color: inkColor, lineSpacing: 5, spaceAfter: 6)
            }
        }
        return output
    }

    static func drawPageChrome(
        in ctx: CGContext,
        mediaBox: CGRect,
        title: String,
        pageNumber: Int,
        marginX: CGFloat
    ) {
        let chromeFont = makeCJKFont(size: 8.5, weight: .regular)
        let mutedColor = CGColor(red: 0.48, green: 0.50, blue: 0.54, alpha: 1)

        if pageNumber > 1 {
            let header = NSAttributedString(string: title, attributes: [
                kCTFontAttributeName as NSAttributedString.Key: chromeFont,
                kCTForegroundColorAttributeName as NSAttributedString.Key: mutedColor
            ])
            let line = CTLineCreateWithAttributedString(header)
            ctx.textPosition = CGPoint(x: marginX, y: mediaBox.height - 34)
            CTLineDraw(line, ctx)
        }

        // 底部分割线 + 页码
        ctx.saveGState()
        ctx.setStrokeColor(CGColor(red: 0.85, green: 0.86, blue: 0.88, alpha: 1))
        ctx.setLineWidth(0.5)
        ctx.move(to: CGPoint(x: marginX, y: 40))
        ctx.addLine(to: CGPoint(x: mediaBox.width - marginX, y: 40))
        ctx.strokePath()
        ctx.restoreGState()

        let footerText = "Kown Deliverable Studio  ·  第 \(pageNumber) 页"
        let footer = NSAttributedString(string: footerText, attributes: [
            kCTFontAttributeName as NSAttributedString.Key: chromeFont,
            kCTForegroundColorAttributeName as NSAttributedString.Key: mutedColor
        ])
        let footerLine = CTLineCreateWithAttributedString(footer)
        ctx.textPosition = CGPoint(x: marginX, y: 24)
        CTLineDraw(footerLine, ctx)
    }

    enum CJKFontWeight { case regular, semibold, bold }

    static func makeCJKFont(size: CGFloat, weight: CJKFontWeight) -> CTFont {
        let candidates: [String]
        switch weight {
        case .bold:
            candidates = ["PingFangSC-Semibold", "HiraginoSansGB-W6", "STHeitiSC-Medium", "Helvetica-Bold"]
        case .semibold:
            candidates = ["PingFangSC-Medium", "PingFangSC-Semibold", "HiraginoSansGB-W6", "Helvetica-Bold"]
        case .regular:
            candidates = ["PingFangSC-Regular", "HiraginoSansGB-W3", "STHeitiSC-Light", "Helvetica"]
        }
        for name in candidates {
            let descriptor = CTFontDescriptorCreateWithNameAndSize(name as CFString, size)
            let font = CTFontCreateWithFontDescriptor(descriptor, size, nil)
            let postScript = CTFontCopyPostScriptName(font) as String
            if postScript.lowercased().contains(name.prefix(8).lowercased()) {
                return font
            }
        }
        return CTFontCreateWithName("Helvetica" as CFString, size, nil)
    }

    /// 如果内容是 HTML，将其中的标题、段落、列表还原为 Markdown 行以获得高质量 PDF 分层排版。
    static func extractReadableTextForPDF(_ content: String) -> String {
        let lower = content.prefix(512).lowercased()
        guard lower.contains("<!doctype html") || lower.contains("<html") || lower.contains("<body") else {
            return content
        }
        var text = content
        // 去掉 <style> 与 <script> 块
        text = text.replacingOccurrences(of: #"(?is)<style[^>]*>.*?</style>"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?is)<script[^>]*>.*?</script>"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?is)<h1[^>]*>(.*?)</h1>"#, with: "\n# $1\n", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?is)<h2[^>]*>(.*?)</h2>"#, with: "\n## $1\n", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?is)<h3[^>]*>(.*?)</h3>"#, with: "\n### $1\n", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?is)<li[^>]*>(.*?)</li>"#, with: "\n- $1", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?is)<p[^>]*>(.*?)</p>"#, with: "\n$1\n", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?is)<br\s*/?>"#, with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?is)<[^>]+>"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
        return text
    }

    static func lines(_ text: String) -> [String] {
        text.components(separatedBy: .newlines)
    }

    static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: "#", with: "")
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
    }

    static func xml(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    static func coreProperties(_ deliverable: Deliverable) -> String {
        let iso = ISO8601DateFormatter().string(from: deliverable.createdAt)
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
          <dc:title>\(xml(deliverable.title))</dc:title>
          <dc:creator>Kown</dc:creator>
          <dcterms:created xsi:type="dcterms:W3CDTF">\(iso)</dcterms:created>
        </cp:coreProperties>
        """
    }

    static func appProperties(app: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties"><Application>\(app)</Application></Properties>
        """
    }

    static func pptContentTypes(slideCount: Int) -> String {
        let slides = (1...slideCount).map {
            "<Override PartName=\"/ppt/slides/slide\($0).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>"
        }.joined()
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
          <Default Extension="xml" ContentType="application/xml"/>
          <Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/>
          <Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>
          <Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>
          \(slides)
        </Types>
        """
    }

    static func pptPresentation(slideCount: Int) -> String {
        let ids = (1...slideCount).map { "<p:sldId id=\"\(255 + $0)\" r:id=\"rId\($0)\"/>" }.joined()
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <p:presentation xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
          <p:sldIdLst>\(ids)</p:sldIdLst>
          <p:sldSz cx="12192000" cy="6858000" type="wide"/>
          <p:notesSz cx="6858000" cy="9144000"/>
        </p:presentation>
        """
    }

    static func pptPresentationRels(slideCount: Int) -> String {
        let rels = (1...slideCount).map {
            "<Relationship Id=\"rId\($0)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide\($0).xml\"/>"
        }.joined()
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\(rels)</Relationships>
        """
    }

    /// 根据 `SlideCard.Layout` 生成不同视觉版式的 16:9 OOXML 幻灯片。
    static func pptStructuredSlide(_ slide: DeliverableStudioService.SlideCard, total: Int) -> String {
        let isDark = slide.layout == .cover || slide.layout == .closing
        let bgHex = isDark ? "0F172A" : "F8FAFC"
        let titleHex = isDark ? "FFFFFF" : "0F172A"
        let bodyHex = isDark ? "CBD5E1" : "334155"
        let accentHex = "0D9488"
        let warmHex = "EA580C"

        var shapes: [String] = []
        var nextID = 2

        func rectShape(name: String, x: Int, y: Int, cx: Int, cy: Int, fillHex: String) -> String {
            defer { nextID += 1 }
            return """
            <p:sp><p:nvSpPr><p:cNvPr id="\(nextID)" name="\(name)"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr>
              <p:spPr><a:xfrm><a:off x="\(x)" y="\(y)"/><a:ext cx="\(cx)" cy="\(cy)"/></a:xfrm><a:prstGeom prst="roundRect"><a:avLst/></a:prstGeom><a:solidFill><a:srgbClr val="\(fillHex)"/></a:solidFill><a:ln><a:noFill/></a:ln></p:spPr>
            </p:sp>
            """
        }

        func textShape(name: String, x: Int, y: Int, cx: Int, cy: Int, lines: [String], size: Int, bold: Bool, colorHex: String) -> String {
            defer { nextID += 1 }
            let runs = lines.prefix(10).map { line in
                "<a:p><a:r><a:rPr lang=\"zh-CN\" sz=\"\(size)\"\(bold ? " b=\"1\"" : "")><a:solidFill><a:srgbClr val=\"\(colorHex)\"/></a:solidFill><a:latin typeface=\"PingFang SC\"/><a:ea typeface=\"PingFang SC\"/></a:rPr><a:t>\(xml(plain(line)))</a:t></a:r></a:p>"
            }.joined()
            return """
            <p:sp><p:nvSpPr><p:cNvPr id="\(nextID)" name="\(name)"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr>
              <p:spPr><a:xfrm><a:off x="\(x)" y="\(y)"/><a:ext cx="\(cx)" cy="\(cy)"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:noFill/></p:spPr>
              <p:txBody><a:bodyPr wrap="square"/><a:lstStyle/>\(runs)</p:txBody>
            </p:sp>
            """
        }

        switch slide.layout {
        case .cover, .closing:
            shapes.append(rectShape(name: "AccentBar", x: 760000, y: 1500000, cx: 1400000, cy: 110000, fillHex: warmHex))
            shapes.append(textShape(name: "Title", x: 760000, y: 1850000, cx: 10600000, cy: 1600000, lines: [slide.title], size: 4000, bold: true, colorHex: titleHex))
            let subLines = ([slide.subtitle].compactMap { $0 } + slide.bullets).prefix(4).map { "• \($0)" }
            if !subLines.isEmpty {
                shapes.append(textShape(name: "Subtitle", x: 760000, y: 3650000, cx: 10400000, cy: 2000000, lines: subLines, size: 2000, bold: false, colorHex: bodyHex))
            }

        case .twoColumn:
            shapes.append(rectShape(name: "TopRule", x: 0, y: 0, cx: 12192000, cy: 120000, fillHex: accentHex))
            shapes.append(textShape(name: "Title", x: 700000, y: 380000, cx: 10600000, cy: 760000, lines: [slide.title], size: 3000, bold: true, colorHex: titleHex))
            shapes.append(rectShape(name: "LeftCard", x: 700000, y: 1350000, cx: 5150000, cy: 4650000, fillHex: "FFFFFF"))
            shapes.append(rectShape(name: "RightCard", x: 6300000, y: 1350000, cx: 5150000, cy: 4650000, fillHex: "FFFFFF"))
            shapes.append(textShape(name: "LeftBody", x: 920000, y: 1600000, cx: 4700000, cy: 4200000, lines: slide.bullets.map { "• \($0)" }, size: 1750, bold: false, colorHex: bodyHex))
            let rightItems = slide.rightColumnBullets.isEmpty ? ["待展开要点"] : slide.rightColumnBullets
            shapes.append(textShape(name: "RightBody", x: 6520000, y: 1600000, cx: 4700000, cy: 4200000, lines: rightItems.map { "• \($0)" }, size: 1750, bold: false, colorHex: bodyHex))

        case .metrics:
            shapes.append(rectShape(name: "TopRule", x: 0, y: 0, cx: 12192000, cy: 120000, fillHex: warmHex))
            shapes.append(textShape(name: "Title", x: 700000, y: 380000, cx: 10600000, cy: 760000, lines: [slide.title], size: 3000, bold: true, colorHex: titleHex))
            let cards = Array(slide.bullets.prefix(3))
            let cardCount = max(1, cards.count)
            let gap = 320000
            let totalWidth = 10800000
            let cardWidth = (totalWidth - gap * (cardCount - 1)) / cardCount
            for (i, item) in cards.enumerated() {
                let x = 700000 + i * (cardWidth + gap)
                shapes.append(rectShape(name: "MetricCard\(i + 1)", x: x, y: 1500000, cx: cardWidth, cy: 4100000, fillHex: "FFFFFF"))
                shapes.append(rectShape(name: "MetricStripe\(i + 1)", x: x, y: 1500000, cx: cardWidth, cy: 140000, fillHex: i % 2 == 0 ? accentHex : warmHex))
                shapes.append(textShape(name: "MetricIndex\(i + 1)", x: x + 220000, y: 1850000, cx: cardWidth - 440000, cy: 520000, lines: ["0\(i + 1)"], size: 2800, bold: true, colorHex: accentHex))
                shapes.append(textShape(name: "MetricText\(i + 1)", x: x + 220000, y: 2550000, cx: cardWidth - 440000, cy: 2700000, lines: [item], size: 1800, bold: false, colorHex: bodyHex))
            }

        case .sectionHeader:
            shapes.append(rectShape(name: "LeftPanel", x: 0, y: 0, cx: 4200000, cy: 6858000, fillHex: accentHex))
            shapes.append(textShape(name: "SectionNum", x: 600000, y: 2600000, cx: 3000000, cy: 900000, lines: ["SECTION 0\(slide.index)"], size: 2200, bold: true, colorHex: "FFFFFF"))
            shapes.append(textShape(name: "Title", x: 4700000, y: 2450000, cx: 6800000, cy: 1400000, lines: [slide.title], size: 3600, bold: true, colorHex: titleHex))
            if !slide.bullets.isEmpty {
                shapes.append(textShape(name: "Body", x: 4700000, y: 3900000, cx: 6800000, cy: 1800000, lines: slide.bullets, size: 1800, bold: false, colorHex: bodyHex))
            }

        case .bullets:
            shapes.append(rectShape(name: "TopRule", x: 0, y: 0, cx: 12192000, cy: 120000, fillHex: accentHex))
            shapes.append(textShape(name: "Title", x: 700000, y: 400000, cx: 10800000, cy: 760000, lines: [slide.title], size: 3000, bold: true, colorHex: titleHex))
            shapes.append(rectShape(name: "ContentCard", x: 700000, y: 1350000, cx: 10800000, cy: 4650000, fillHex: "FFFFFF"))
            let bulletLines = slide.bullets.isEmpty
                ? [slide.subtitle ?? slide.title]
                : slide.bullets.map { "•  \($0)" }
            shapes.append(textShape(name: "Body", x: 960000, y: 1620000, cx: 10200000, cy: 4200000, lines: bulletLines, size: 1900, bold: false, colorHex: bodyHex))
        }

        // 页脚（品牌 + 页码）
        shapes.append(textShape(
            name: "Footer",
            x: 700000,
            y: 6260000,
            cx: 10800000,
            cy: 360000,
            lines: ["Kown Deliverable Studio  ·  \(slide.layout.displayName)  ·  \(slide.index) / \(total)"],
            size: 1100,
            bold: false,
            colorHex: isDark ? "94A3B8" : "64748B"
        ))

        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
          <p:cSld>
            <p:bg><p:bgPr><a:solidFill><a:srgbClr val="\(bgHex)"/></a:solidFill><a:effectLst/></p:bgPr></p:bg>
            <p:spTree>
              <p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>
              \(shapes.joined(separator: "\n              "))
            </p:spTree>
          </p:cSld>
        </p:sld>
        """
    }
}

private enum ZipArchive {
    static func make(entries: [(String, String)]) -> Data {
        make(entries: entries.map { ($0.0, Data($0.1.utf8)) })
    }

    static func make(entries: [(String, Data)]) -> Data {
        var out = Data()
        var central = Data()
        for (name, data) in entries {
            let nameData = Data(name.utf8)
            let offset = UInt32(out.count)
            let crc = CRC32.checksum(data)
            out.u32(0x04034b50); out.u16(20); out.u16(0); out.u16(0); out.u16(0); out.u16(0)
            out.u32(crc); out.u32(UInt32(data.count)); out.u32(UInt32(data.count))
            out.u16(UInt16(nameData.count)); out.u16(0); out.append(nameData); out.append(data)

            central.u32(0x02014b50); central.u16(20); central.u16(20); central.u16(0); central.u16(0); central.u16(0); central.u16(0)
            central.u32(crc); central.u32(UInt32(data.count)); central.u32(UInt32(data.count))
            central.u16(UInt16(nameData.count)); central.u16(0); central.u16(0); central.u16(0); central.u16(0); central.u32(0); central.u32(offset)
            central.append(nameData)
        }
        let centralOffset = UInt32(out.count)
        out.append(central)
        out.u32(0x06054b50); out.u16(0); out.u16(0); out.u16(UInt16(entries.count)); out.u16(UInt16(entries.count))
        out.u32(UInt32(central.count)); out.u32(centralOffset); out.u16(0)
        return out
    }
}

private enum CRC32 {
    static let table: [UInt32] = (0..<256).map { i in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? (0xedb88320 ^ (c >> 1)) : (c >> 1) }
        return c
    }

    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xffffffff
        for byte in data {
            crc = table[Int((crc ^ UInt32(byte)) & 0xff)] ^ (crc >> 8)
        }
        return crc ^ 0xffffffff
    }
}

private extension Data {
    mutating func u16(_ value: UInt16) {
        append(UInt8(value & 0xff))
        append(UInt8((value >> 8) & 0xff))
    }

    mutating func u32(_ value: UInt32) {
        append(UInt8(value & 0xff))
        append(UInt8((value >> 8) & 0xff))
        append(UInt8((value >> 16) & 0xff))
        append(UInt8((value >> 24) & 0xff))
    }
}
