import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// `fetch_url` 网页精读结果。
struct FetchedWebPage: Sendable, Equatable {
    let url: String
    let title: String
    let markdown: String
    /// 实际生效的抓取通道（`"firecrawl"` 或 `"local"`）。
    let source: String
    let truncated: Bool
}

/// 网页抓取错误（含私网 SSRF 安全拦截）。
enum WebFetchError: Error, LocalizedError, Equatable {
    case invalidURL(String)
    case unsupportedScheme(String)
    case blockedPrivateHost(String)
    case httpError(Int)
    case responseTooLarge
    case emptyContent

    var errorDescription: String? {
        switch self {
        case .invalidURL(let raw):
            return "无效的 URL：\(raw)"
        case .unsupportedScheme(let scheme):
            return "出于安全策略，不支持该协议：\(scheme)（仅允许 http / https）"
        case .blockedPrivateHost(let host):
            return "SSRF 安全拦截：禁止抓取内网/回环/元数据地址（\(host)）"
        case .httpError(let status):
            return "网页请求失败（HTTP \(status)）"
        case .responseTooLarge:
            return "网页体积超过安全上限（5 MB）"
        case .emptyContent:
            return "未能从该页面提取到有效正文"
        }
    }
}

/// 本地网页精读服务：
/// 1) 严格 SSRF 安全校验（拦截非 http/https、localhost、RFC 1918 私网、链路本地/云元数据 169.254.169.254、IPv6 私网与重定向绕过）；
/// 2) 优先走已配置的 Firecrawl `/v1/scrape`，无 Key 或失败时自动无感降级本机 `URLSession` + HTML-to-Markdown 正文提取。
enum LocalWebFetcher {
    static let defaultMaxChars = 24_000
    static let maxDownloadBytes = 5 * 1024 * 1024

    // MARK: - 公开抓取入口

    static func fetch(
        url urlString: String,
        webSearchSession: WebSearchSession? = nil,
        maxChars: Int = defaultMaxChars
    ) async throws -> FetchedWebPage {
        let safeURL = try validateURL(urlString)
        let cap = max(500, min(maxChars, 120_000))

        // 1) 优先尝试 Firecrawl /v1/scrape（如果用户配置了 Firecrawl API Key）
        if let session = webSearchSession {
            let firecrawlKey = session.effectiveAPIKeys[.firecrawl]
                ?? (session.config.engine == .firecrawl ? session.apiKey : nil)
            if let key = firecrawlKey, !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let fc = FirecrawlClient(
                    baseURL: session.config.resolvedBaseURL(for: .firecrawl),
                    apiKey: key
                )
                if let scraped = try? await fc.scrape(url: safeURL.absoluteString),
                   !scraped.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let (body, truncated) = clip(scraped.markdown, maxChars: cap)
                    return FetchedWebPage(
                        url: safeURL.absoluteString,
                        title: scraped.title.isEmpty ? safeURL.absoluteString : scraped.title,
                        markdown: body,
                        source: "firecrawl",
                        truncated: truncated
                    )
                }
            }
        }

        // 2) 自动降级本机 URLSession + HTML-to-Markdown（含 DNS 解析与 3xx 重定向 SSRF 防护）
        try validateResolvedAddresses(for: safeURL)

        let delegate = SSRFSafeRedirectDelegate()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        var req = URLRequest(url: safeURL)
        req.httpMethod = "GET"
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Kown/2.0", forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml,text/markdown,text/plain;q=0.9,*/*;q=0.5", forHTTPHeaderField: "Accept")
        req.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")

        let (data, response) = try await session.data(for: req)
        if let blocked = delegate.blockedHost {
            throw WebFetchError.blockedPrivateHost(blocked)
        }
        guard data.count <= maxDownloadBytes else {
            throw WebFetchError.responseTooLarge
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw WebFetchError.httpError(http.statusCode)
        }

        let finalURL = response.url ?? safeURL
        let mime = (response.mimeType ?? "").lowercased()
        let rawText = decodeText(data: data, response: response)

        let title: String
        let markdown: String
        if mime.contains("html") || rawText.lowercased().contains("<html") || rawText.lowercased().contains("<body") {
            let extracted = extractMarkdown(fromHTML: rawText, baseURL: finalURL)
            title = extracted.title.isEmpty ? finalURL.absoluteString : extracted.title
            markdown = extracted.markdown
        } else {
            title = finalURL.lastPathComponent.isEmpty ? finalURL.absoluteString : finalURL.lastPathComponent
            markdown = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        guard !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WebFetchError.emptyContent
        }
        let (body, truncated) = clip(markdown, maxChars: cap)
        return FetchedWebPage(
            url: finalURL.absoluteString,
            title: title,
            markdown: body,
            source: "local",
            truncated: truncated
        )
    }

    // MARK: - SSRF 安全校验

    /// 纯静态 URL 校验：拦截非 http/https、localhost、私网 IPv4/IPv6、链路本地与云元数据地址。
    static func validateURL(_ rawString: String) throws -> URL {
        let trimmed = rawString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed) else {
            throw WebFetchError.invalidURL(rawString)
        }
        guard let scheme = url.scheme?.lowercased() else {
            throw WebFetchError.invalidURL(rawString)
        }
        guard scheme == "http" || scheme == "https" else {
            throw WebFetchError.unsupportedScheme(scheme)
        }
        guard let rawHost = url.host, !rawHost.isEmpty else {
            throw WebFetchError.invalidURL(rawString)
        }
        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if isPrivateOrBlockedHost(host) {
            throw WebFetchError.blockedPrivateHost(host)
        }
        return url
    }

    static func isPrivateOrBlockedHost(_ rawHost: String) -> Bool {
        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[] ."))
        guard !host.isEmpty else { return true }

        // 常见本机、内网与云元数据域名
        let blockedExact: Set<String> = [
            "localhost",
            "localhost.localdomain",
            "ip6-localhost",
            "ip6-loopback",
            "metadata.google.internal",
            "metadata.goog",
            "instance-data"
        ]
        if blockedExact.contains(host) { return true }
        if host.hasSuffix(".localhost") || host.hasSuffix(".local") || host.hasSuffix(".internal") || host.hasSuffix(".home.arpa") {
            return true
        }

        // 检查 IPv4 字面量（含标准点分十进制与十进制整数 IP 绕过如 2130706433）
        if let ipv4 = parseIPv4(host) {
            return isPrivateIPv4(ipv4)
        }

        // 检查 IPv6 字面量（含 ::1 / :: / fc00::/7 / fe80::/10 / ::ffff:a.b.c.d）
        if host.contains(":") {
            return isPrivateIPv6(host)
        }

        return false
    }

    private static func parseIPv4(_ host: String) -> UInt32? {
        // 标准 a.b.c.d（同时支持八进制/十六进制数字段）
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count == 4 {
            var octets: [UInt32] = []
            for p in parts {
                let s = String(p)
                guard let v = parseIPComponent(s), v <= 255 else { return nil }
                octets.append(v)
            }
            return (octets[0] << 24) | (octets[1] << 16) | (octets[2] << 8) | octets[3]
        }
        // 纯整数 IPv4 绕过（如 http://2130706433）
        if parts.count == 1, let single = parseIPComponent(host) {
            return single
        }
        return nil
    }

    private static func parseIPComponent(_ s: String) -> UInt32? {
        guard !s.isEmpty else { return nil }
        if s.hasPrefix("0x") || s.hasPrefix("0X") {
            return UInt32(s.dropFirst(2), radix: 16)
        }
        if s.hasPrefix("0") && s.count > 1 && s.allSatisfy({ $0 >= "0" && $0 <= "7" }) {
            return UInt32(s, radix: 8)
        }
        return UInt32(s, radix: 10)
    }

    static func isPrivateIPv4(_ ip: UInt32) -> Bool {
        let a = (ip >> 24) & 0xFF
        let b = (ip >> 16) & 0xFF
        if a == 0 { return true }                       // 0.0.0.0/8
        if a == 10 { return true }                      // 10.0.0.0/8
        if a == 127 { return true }                     // 127.0.0.0/8 (loopback)
        if a == 169 && b == 254 { return true }         // 169.254.0.0/16 (link-local & cloud metadata)
        if a == 172 && (16...31).contains(b) { return true } // 172.16.0.0/12
        if a == 192 && b == 168 { return true }         // 192.168.0.0/16
        if a == 100 && (64...127).contains(b) { return true } // 100.64.0.0/10 (CGNAT)
        if a >= 224 { return true }                     // multicast & reserved
        return false
    }

    private static func isPrivateIPv6(_ host: String) -> Bool {
        let clean = host.split(separator: "%").first.map(String.init) ?? host
        #if canImport(Darwin)
        var addr = in6_addr()
        if inet_pton(AF_INET6, clean, &addr) == 1 {
            let bytes = withUnsafeBytes(of: addr) { Array($0) }
            guard bytes.count == 16 else { return true }
            // :: (unspecified) or ::1 (loopback)
            if bytes[0..<15].allSatisfy({ $0 == 0 }) && (bytes[15] == 0 || bytes[15] == 1) {
                return true
            }
            // fc00::/7 (Unique Local Address)
            if (bytes[0] & 0xFE) == 0xFC { return true }
            // fe80::/10 (Link-Local)
            if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 { return true }
            // ff00::/8 (Multicast)
            if bytes[0] == 0xFF { return true }
            // ::ffff:0:0/96 (IPv4-mapped IPv6)
            if bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xFF && bytes[11] == 0xFF {
                let ipv4 = (UInt32(bytes[12]) << 24)
                    | (UInt32(bytes[13]) << 16)
                    | (UInt32(bytes[14]) << 8)
                    | UInt32(bytes[15])
                return isPrivateIPv4(ipv4)
            }
            return false
        }
        #endif
        // 无法解析的 IPv6 字面量按保守策略拦截
        return true
    }

    /// 对域名执行 DNS 解析检查，防止 DNS Rebinding / 内网域名指向私网 IP。
    private static func validateResolvedAddresses(for url: URL) throws {
        #if canImport(Darwin)
        guard let host = url.host else { return }
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &res) == 0, let first = res else { return }
        defer { freeaddrinfo(first) }

        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let current = cursor {
            if let sa = current.pointee.ai_addr {
                var hostBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(sa, current.pointee.ai_addrlen, &hostBuf, socklen_t(hostBuf.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let utf8Bytes = hostBuf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                    let ip = String(decoding: utf8Bytes, as: UTF8.self)
                    if isPrivateOrBlockedHost(ip) {
                        throw WebFetchError.blockedPrivateHost("\(host) -> \(ip)")
                    }
                }
            }
            cursor = current.pointee.ai_next
        }
        #endif
    }

    // MARK: - HTML-to-Markdown 正文提取（纯静态函数，便于单测）

    static func extractMarkdown(fromHTML html: String, baseURL: URL? = nil) -> (title: String, markdown: String) {
        let title = extractTitle(from: html)

        // 1) 移除注释、脚本、样式、无正文装饰区域
        var cleaned = html
        cleaned = removingPattern(cleaned, pattern: #"<!--[\s\S]*?-->"#)
        for tag in ["script", "style", "noscript", "svg", "iframe", "canvas", "template", "nav", "footer", "aside", "form"] {
            cleaned = removingPattern(cleaned, pattern: #"(?is)<\s*\#(tag)\b[^>]*>[\s\S]*?<\s*/\s*\#(tag)\s*>"#)
        }

        // 2) 优先提取 <article> 或 <main> 主体区域（若有足够正文），避开侧边栏/页眉噪声
        let region: String
        if let article = firstTagInnerHTML(in: cleaned, tag: "article"), plainTextLength(article) >= 120 {
            region = article
        } else if let main = firstTagInnerHTML(in: cleaned, tag: "main"), plainTextLength(main) >= 120 {
            region = main
        } else if let body = firstTagInnerHTML(in: cleaned, tag: "body") {
            region = body
        } else {
            region = cleaned
        }

        var md = region

        // 3) 代码块 <pre><code>...</code></pre>
        md = replacingPattern(md, pattern: #"(?is)<pre\b[^>]*>\s*(?:<code\b[^>]*>)?([\s\S]*?)(?:</code>)?\s*</pre>"#) { groups in
            let code = decodeHTMLEntities(stripAllTags(groups[1])).trimmingCharacters(in: .newlines)
            return "\n```\n\(code)\n```\n"
        }

        // 4) 行内代码 <code>...</code>
        md = replacingPattern(md, pattern: #"(?is)<code\b[^>]*>([\s\S]*?)</code>"#) { groups in
            let code = decodeHTMLEntities(stripAllTags(groups[1])).trimmingCharacters(in: .whitespacesAndNewlines)
            return code.isEmpty ? "" : "`\(code)`"
        }

        // 5) 标题 <h1>..<h6>
        for level in 1...6 {
            let hashes = String(repeating: "#", count: level)
            md = replacingPattern(md, pattern: #"(?is)<h\#(level)\b[^>]*>([\s\S]*?)</h\#(level)>"#) { groups in
                let heading = collapseInlineSpaces(decodeHTMLEntities(stripAllTags(groups[1])))
                return heading.isEmpty ? "" : "\n\n\(hashes) \(heading)\n\n"
            }
        }

        // 6) 超链接 <a href="...">text</a>
        md = replacingPattern(md, pattern: #"(?is)<a\b[^>]*href\s*=\s*["']([^"']+)["'][^>]*>([\s\S]*?)</a>"#) { groups in
            let href = decodeHTMLEntities(groups[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            let label = collapseInlineSpaces(decodeHTMLEntities(stripAllTags(groups[2])))
            guard !label.isEmpty else { return "" }
            if href.isEmpty || href.hasPrefix("#") || href.lowercased().hasPrefix("javascript:") {
                return label
            }
            let resolved: String
            if let baseURL, let abs = URL(string: href, relativeTo: baseURL)?.absoluteString {
                resolved = abs
            } else {
                resolved = href
            }
            return "[\(label)](\(resolved))"
        }

        // 7) 强调与引用
        md = replacingPattern(md, pattern: #"(?is)<(?:strong|b)\b[^>]*>([\s\S]*?)</(?:strong|b)>"#) { groups in
            let inner = collapseInlineSpaces(decodeHTMLEntities(stripAllTags(groups[1])))
            return inner.isEmpty ? "" : "**\(inner)**"
        }
        md = replacingPattern(md, pattern: #"(?is)<blockquote\b[^>]*>([\s\S]*?)</blockquote>"#) { groups in
            let inner = collapseInlineSpaces(decodeHTMLEntities(stripAllTags(groups[1])))
            return inner.isEmpty ? "" : "\n> \(inner)\n"
        }

        // 8) 列表项 <li> 与段落换行
        md = replacingPattern(md, pattern: #"(?is)<li\b[^>]*>([\s\S]*?)</li>"#) { groups in
            let item = collapseInlineSpaces(decodeHTMLEntities(stripAllTags(groups[1])))
            return item.isEmpty ? "" : "\n- \(item)"
        }
        md = replacingPattern(md, pattern: #"(?is)<br\s*/?>"#) { _ in "\n" }
        md = replacingPattern(md, pattern: #"(?is)</(?:p|div|section|tr|header|article|ul|ol|table)>"#) { _ in "\n\n" }
        md = replacingPattern(md, pattern: #"(?is)<(?:td|th)\b[^>]*>"#) { _ in " | " }

        // 9) 清理残留标签 + 解码 HTML 实体 + 规范化空行
        md = stripAllTags(md)
        md = decodeHTMLEntities(md)
        md = normalizeMarkdownWhitespace(md)

        return (title: title, markdown: md)
    }

    private static func extractTitle(from html: String) -> String {
        if let raw = firstTagInnerHTML(in: html, tag: "title") {
            let t = collapseInlineSpaces(decodeHTMLEntities(stripAllTags(raw)))
            if !t.isEmpty { return t }
        }
        if let re = try? NSRegularExpression(pattern: #"(?is)<meta[^>]+property\s*=\s*["']og:title["'][^>]+content\s*=\s*["']([^"']+)["']"#),
           let m = re.firstMatch(in: html, range: NSRange(location: 0, length: (html as NSString).length)),
           m.numberOfRanges >= 2 {
            let s = (html as NSString).substring(with: m.range(at: 1))
            let t = collapseInlineSpaces(decodeHTMLEntities(s))
            if !t.isEmpty { return t }
        }
        if let h1 = firstTagInnerHTML(in: html, tag: "h1") {
            let t = collapseInlineSpaces(decodeHTMLEntities(stripAllTags(h1)))
            if !t.isEmpty { return t }
        }
        return ""
    }

    private static func firstTagInnerHTML(in html: String, tag: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: #"(?is)<\s*\#(tag)\b[^>]*>([\s\S]*?)<\s*/\s*\#(tag)\s*>"#) else {
            return nil
        }
        let ns = html as NSString
        guard let m = re.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges >= 2 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    private static func plainTextLength(_ html: String) -> Int {
        collapseInlineSpaces(decodeHTMLEntities(stripAllTags(html))).count
    }

    private static func stripAllTags(_ s: String) -> String {
        removingPattern(s, pattern: #"<[^>]+>"#)
    }

    private static func removingPattern(_ s: String, pattern: String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return s }
        return re.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: "")
    }

    private static func replacingPattern(_ s: String, pattern: String, transform: ([String]) -> String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return s }
        let ns = s as NSString
        let matches = re.matches(in: s, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return s }
        var out = ""
        var last = 0
        for m in matches {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            var groups: [String] = []
            for idx in 0..<m.numberOfRanges {
                let r = m.range(at: idx)
                groups.append(r.location == NSNotFound ? "" : ns.substring(with: r))
            }
            out += transform(groups)
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }

    static func decodeHTMLEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = s
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&mdash;", with: "—")
            .replacingOccurrences(of: "&ndash;", with: "–")
            .replacingOccurrences(of: "&hellip;", with: "…")
            .replacingOccurrences(of: "&copy;", with: "©")

        // 数字实体 &#123; 与十六进制 &#x1F600;
        out = replacingPattern(out, pattern: #"&#(x[0-9a-fA-F]+|\d+);"#) { groups in
            let token = groups[1]
            let codePoint: UInt32?
            if token.hasPrefix("x") || token.hasPrefix("X") {
                codePoint = UInt32(token.dropFirst(), radix: 16)
            } else {
                codePoint = UInt32(token, radix: 10)
            }
            if let cp = codePoint, let scalar = UnicodeScalar(cp) {
                return String(scalar)
            }
            return groups[0]
        }
        return out
    }

    private static func collapseInlineSpaces(_ s: String) -> String {
        s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizeMarkdownWhitespace(_ s: String) -> String {
        let lines = s
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                let str = String(line)
                if str.hasPrefix("```") { return str }
                return str.trimmingCharacters(in: .whitespaces)
            }
        var out: [String] = []
        var blankRun = 0
        for line in lines {
            if line.isEmpty {
                blankRun += 1
                if blankRun <= 1 { out.append("") }
            } else {
                blankRun = 0
                out.append(line)
            }
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeText(data: Data, response: URLResponse) -> String {
        if let name = response.textEncodingName {
            let cfEnc = CFStringConvertIANACharSetNameToEncoding(name as CFString)
            if cfEnc != kCFStringEncodingInvalidId {
                let nsEnc = CFStringConvertEncodingToNSStringEncoding(cfEnc)
                if let decoded = String(data: data, encoding: String.Encoding(rawValue: nsEnc)) {
                    return decoded
                }
            }
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func clip(_ text: String, maxChars: Int) -> (String, Bool) {
        guard text.count > maxChars else { return (text, false) }
        return (String(text.prefix(maxChars)) + "\n\n…(网页正文已截断至 \(maxChars) 字)", true)
    }
}

/// 防止 HTTP 3xx 重定向绕过 SSRF 校验（例如公开站点 302 跳转到 `http://127.0.0.1` 或 `http://169.254.169.254`）。
private final class SSRFSafeRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var _blockedHost: String?

    var blockedHost: String? {
        lock.lock(); defer { lock.unlock() }
        return _blockedHost
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let nextURL = request.url else {
            completionHandler(nil)
            return
        }
        do {
            _ = try LocalWebFetcher.validateURL(nextURL.absoluteString)
            completionHandler(request)
        } catch {
            lock.lock()
            _blockedHost = nextURL.host ?? nextURL.absoluteString
            lock.unlock()
            completionHandler(nil)
        }
    }
}
