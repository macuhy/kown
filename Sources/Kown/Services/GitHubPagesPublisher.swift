import Foundation
import CryptoKit

/// Artifact 一键发布到 GitHub Pages。
///
/// 设计:
/// - **专用仓库 `kown-pages`**(不是 `<username>.github.io`):后者一个账号只有一个、
///   且很多人已用作个人主页,新建/复用都可能撞车;专用仓库实现成本最低、互不干扰。
/// - 发布 = `putFile` 把自包含 HTML 写到 `pages/<slug>.html`(复用 `GitHubClient` 的 Contents API,
///   已有文件自动带 sha 覆盖更新)。
/// - 仓库不存在时自动创建(**公开**,Pages 需要公开仓库才能免费托管),并尽力调 Pages API 开启站点;
///   API 开不了(权限/计划限制)时不报错,提示用户去仓库设置手动开一次。
/// - 页面最终地址:`https://<username>.github.io/kown-pages/pages/<slug>.html`。
struct GitHubPagesPublisher: Sendable {
    let token: String

    /// 发布专用仓库名。
    static let repoName = "kown-pages"

    private static let api = "https://api.github.com"

    /// 一次发布的结果。
    struct Result: Sendable {
        /// 页面最终地址(Pages 站点 URL,不是 commit 地址)。
        let pageURL: String
        /// 是否覆盖了已存在的文件(更新)而非新建。
        let isUpdate: Bool
        /// 本次是否(尝试)新开启了 Pages 站点 —— true 时提示用户首次生效要等几分钟。
        let pagesJustEnabled: Bool
        /// Pages 开启失败(API 不允许等),需要用户去仓库设置手动开一次。
        let needsManualPagesSetup: Bool
        /// 发布前 SafeShare PII 脱敏安检统计报告。
        let sanitizationReport: ExportSanitizationReport

        init(
            pageURL: String,
            isUpdate: Bool,
            pagesJustEnabled: Bool,
            needsManualPagesSetup: Bool,
            sanitizationReport: ExportSanitizationReport = .clean
        ) {
            self.pageURL = pageURL
            self.isUpdate = isUpdate
            self.pagesJustEnabled = pagesJustEnabled
            self.needsManualPagesSetup = needsManualPagesSetup
            self.sanitizationReport = sanitizationReport
        }
    }

    /// 社媒推广目标平台。
    enum SocialPromoPlatform: String, CaseIterable, Sendable {
        case xiaohongshu
        case wechatMoments
        case weibo
        case xTwitter
        case jike

        var displayName: String {
            switch self {
            case .xiaohongshu:   return "小红书"
            case .wechatMoments: return "朋友圈"
            case .weibo:         return "微博"
            case .xTwitter:      return "X / Twitter"
            case .jike:          return "即刻 / 社群"
            }
        }
    }

    /// 单个平台的社媒推广短文案结构。
    struct SocialPromoCopy: Equatable, Sendable {
        let platform: SocialPromoPlatform
        let headline: String
        let body: String
        let hashtags: [String]
        let shareURL: String

        var fullText: String {
            var parts: [String] = []
            if !headline.isEmpty { parts.append(headline) }
            if !body.isEmpty { parts.append(body) }
            if !shareURL.isEmpty { parts.append("👉 \(shareURL)") }
            if !hashtags.isEmpty { parts.append(hashtags.joined(separator: " ")) }
            return parts.joined(separator: "\n")
        }
    }

    /// HTML XSS 安全净化统计结果。
    struct HTMLSecuritySanitizationResult: Equatable, Sendable {
        let html: String
        let strippedScriptCount: Int
        let strippedEventHandlerCount: Int
        let strippedDangerousTagCount: Int
        let preservedWhitelistedScriptCount: Int

        var totalStripped: Int {
            strippedScriptCount + strippedEventHandlerCount + strippedDangerousTagCount
        }
    }

    // MARK: - 发布前 SafeShare + XSS 双重安检阀

    /// 为 Kown 内建受控内联脚本计算确定性 SHA-256 完整性指纹（用于 Pages 发布白名单核验）。
    static func scriptIntegrityToken(for scriptBody: String) -> String {
        let normalized = scriptBody.trimmingCharacters(in: .whitespacesAndNewlines)
        let digest = SHA256.hash(data: Data(normalized.utf8))
        return String(digest.map { String(format: "%02x", $0) }.joined().prefix(24))
    }

    /// 在发布至公开 GitHub Pages 前清洗危险 XSS 载荷（`<script on*>`、任意未授权 `<script>`、内联 `on*` 事件属性、
    /// `javascript:` / `vbscript:` / `data:text/html` 协议、以及 `<iframe>/<object>/<embed>/<base>/<meta refresh>`），
    /// 同时对白名单内建对战页/阅读页保留通过完整性核验的受控内联脚本与安全 JSON 数据块。
    static func sanitizeHTMLForXSS(_ html: String) -> HTMLSecuritySanitizationResult {
        guard !html.isEmpty else {
            return HTMLSecuritySanitizationResult(
                html: html,
                strippedScriptCount: 0,
                strippedEventHandlerCount: 0,
                strippedDangerousTagCount: 0,
                preservedWhitelistedScriptCount: 0
            )
        }

        let isTrustedKownPage =
            html.contains("<meta name=\"generator\" content=\"Kown Interactive Battle Exporter\">")
            || html.contains("<meta name=\"generator\" content=\"Kown\">")

        var working = html
        var preservedBlocks: [String] = []
        var strippedScripts = 0
        var strippedEvents = 0
        var strippedDangerousTags = 0

        // 1) 检查并处理所有成对 <script ...>...</script> 标签
        if let scriptRegex = try? NSRegularExpression(pattern: #"(?is)<script\b([^>]*)>(.*?)</script\s*>"#) {
            let ns = working as NSString
            let matches = scriptRegex.matches(in: working, options: [], range: NSRange(location: 0, length: ns.length))
            if !matches.isEmpty {
                let mutable = NSMutableString(string: working)
                for match in matches.reversed() {
                    let attrs = ns.substring(with: match.range(at: 1))
                    let body = ns.substring(with: match.range(at: 2))
                    let hasSrc = regexMatches(attrs, pattern: #"(?i)\bsrc\s*="#)
                    let hasEventHandler = regexMatches(attrs, pattern: #"(?i)\bon[a-z]+\s*="#)

                    let isWhitelistedJSON = isTrustedKownPage
                        && !hasSrc && !hasEventHandler
                        && regexMatches(attrs, pattern: #"(?i)\btype\s*=\s*["']application/json["']"#)
                        && regexMatches(attrs, pattern: #"(?i)\bid\s*=\s*["']kown-battle-data["']"#)

                    var isWhitelistedBuiltinScript = false
                    if isTrustedKownPage && !hasSrc && !hasEventHandler,
                       regexMatches(attrs, pattern: #"(?i)\bdata-kown-builtin\s*=\s*["'](battle|reader)["']"#),
                       let sig = firstCapture(in: attrs, pattern: #"(?i)\bdata-kown-sig\s*=\s*["']([0-9a-f]{24})["']"#),
                       sig.lowercased() == scriptIntegrityToken(for: body).lowercased() {
                        isWhitelistedBuiltinScript = true
                    }

                    if isWhitelistedJSON || isWhitelistedBuiltinScript {
                        let safeBody = isWhitelistedJSON
                            ? MiniMarkdown.escapeForInlineScript(body)
                            : MiniMarkdown.safeInlineScript(body)
                        let preservedTag = "<script\(attrs)>\(safeBody)</script>"
                        let token = "\u{0}KOWN_SAFE_SCRIPT_\(preservedBlocks.count)\u{0}"
                        preservedBlocks.append(preservedTag)
                        mutable.replaceCharacters(in: match.range, with: token)
                    } else {
                        strippedScripts += 1
                        mutable.replaceCharacters(in: match.range, with: "")
                    }
                }
                working = mutable as String
            }
        }

        // 1b) 清除未闭合或自闭合的残留 <script ...> 标签（如 <script onload=alert(1)>）
        if let strayScript = try? NSRegularExpression(pattern: #"(?is)<script\b[^>]*>"#) {
            let count = strayScript.numberOfMatches(in: working, options: [], range: NSRange(location: 0, length: (working as NSString).length))
            if count > 0 {
                strippedScripts += count
                working = strayScript.stringByReplacingMatches(
                    in: working,
                    options: [],
                    range: NSRange(location: 0, length: (working as NSString).length),
                    withTemplate: ""
                )
            }
        }

        // 2) 剥离危险嵌入/跳转标签（iframe / object / embed / applet / base / meta refresh）
        let dangerousTagPatterns = [
            #"(?is)<(iframe|object|embed|applet|base)\b[^>]*>.*?</\1\s*>"#,
            #"(?is)<(iframe|object|embed|applet|base)\b[^>]*/?>"#,
            #"(?is)<meta\b[^>]*http-equiv\s*=\s*["']?refresh["']?[^>]*>"#
        ]
        for pattern in dangerousTagPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(location: 0, length: (working as NSString).length)
                let hits = regex.numberOfMatches(in: working, options: [], range: range)
                if hits > 0 {
                    strippedDangerousTags += hits
                    working = regex.stringByReplacingMatches(in: working, options: [], range: range, withTemplate: "")
                }
            }
        }

        // 3) 仅在 HTML 标签内部剥离内联 on* 事件处理器与 javascript:/vbscript:/data:text/html 协议
        if let tagRegex = try? NSRegularExpression(pattern: #"(?s)<[a-zA-Z][^>]*>"#) {
            let ns = working as NSString
            let tagMatches = tagRegex.matches(in: working, options: [], range: NSRange(location: 0, length: ns.length))
            if !tagMatches.isEmpty {
                let mutable = NSMutableString(string: working)
                for match in tagMatches.reversed() {
                    var tag = ns.substring(with: match.range)
                    let originalTag = tag

                    // 移除所有 on* 事件属性（双引号 / 单引号 / 无引号）
                    if let evRegex = try? NSRegularExpression(
                        pattern: #"(?i)\s+on[a-z]+\s*=\s*(?:"[^"]*"|'[^']*'|[^\s"'=<>`]+)"#
                    ) {
                        let r = NSRange(location: 0, length: (tag as NSString).length)
                        let hits = evRegex.numberOfMatches(in: tag, options: [], range: r)
                        if hits > 0 {
                            strippedEvents += hits
                            tag = evRegex.stringByReplacingMatches(in: tag, options: [], range: r, withTemplate: "")
                        }
                    }

                    // 拦截 href / src / action / formaction 中的危险伪协议
                    if let protoRegex = try? NSRegularExpression(
                        pattern: #"(?i)\b(href|src|action|formaction)\s*=\s*(?:"\s*(?:(?:javascript|vbscript)\s*:|data\s*:\s*text/html)[^"]*"|'\s*(?:(?:javascript|vbscript)\s*:|data\s*:\s*text/html)[^']*'|[^\s"'=<>`]*(?:(?:javascript|vbscript)\s*:|data\s*:\s*text/html)[^\s"'=<>`]*)"#
                    ) {
                        let r = NSRange(location: 0, length: (tag as NSString).length)
                        let hits = protoRegex.numberOfMatches(in: tag, options: [], range: r)
                        if hits > 0 {
                            strippedEvents += hits
                            tag = protoRegex.stringByReplacingMatches(in: tag, options: [], range: r, withTemplate: "$1=\"#\"")
                        }
                    }

                    if tag != originalTag {
                        mutable.replaceCharacters(in: match.range, with: tag)
                    }
                }
                working = mutable as String
            }
        }

        // 4) 还原通过白名单校验的受控内建脚本块
        for (idx, block) in preservedBlocks.enumerated() {
            working = working.replacingOccurrences(of: "\u{0}KOWN_SAFE_SCRIPT_\(idx)\u{0}", with: block)
        }

        return HTMLSecuritySanitizationResult(
            html: working,
            strippedScriptCount: strippedScripts,
            strippedEventHandlerCount: strippedEvents,
            strippedDangerousTagCount: strippedDangerousTags,
            preservedWhitelistedScriptCount: preservedBlocks.count
        )
    }

    /// 在推送到公开 GitHub Pages 仓库前，对 HTML 执行 XSS 净化与 SafeShare 脱敏保护（默认启用），
    /// 堵住危险脚本注入与手机号 / 邮箱 / 身份证 / 银行卡 / 人名 / 密钥被公网泄露的风险。
    static func prepareHTMLForPublish(
        _ html: String,
        sanitization: ExportSanitizationOptions = ExportSanitizer.defaultOptions
    ) -> ExportSanitizationResult {
        let xssSanitized = sanitizeHTMLForXSS(html)
        return ExportSanitizer.sanitize(xssSanitized.html, options: sanitization)
    }

    // MARK: - 发布主流程

    /// 把自包含 HTML 发布到 `kown-pages` 仓库的 `pages/<slug>.html`。
    /// 步骤:slug 强清洗 → XSS 净化 + SafeShare 脱敏安检 → 取用户名 → 安全 URL 校验 → 确保仓库存在 → 写文件 → 尽力开启 Pages。
    func publish(
        slug: String,
        html: String,
        sanitization: ExportSanitizationOptions = ExportSanitizer.defaultOptions
    ) async throws -> Result {
        let safeSlug = Self.normalizedSlug(slug, fallbackSeed: html)
        let prepared = Self.prepareHTMLForPublish(html, sanitization: sanitization)
        let login = try await currentUserLogin()
        let pageURL = try Self.buildSafePageURL(owner: login, slug: safeSlug)
        let (created, branch) = try await ensureRepo(owner: login)

        let client = GitHubClient(token: token)
        let path = "pages/\(safeSlug).html"
        // 已有文件需带旧 sha 才能覆盖(Contents API 约定)。
        let existing = try await client.getFile(owner: login, repo: Self.repoName, path: path, branch: branch)
        let isUpdate = existing.sha != nil
        let message = isUpdate ? "更新页面 \(safeSlug)(via Kown)" : "发布页面 \(safeSlug)(via Kown)"
        _ = try await client.putFile(owner: login, repo: Self.repoName, path: path,
                                     content: prepared.text, message: message, branch: branch, sha: existing.sha)

        // 尽力开启 Pages:已开启 → 什么都不做;开不了 → 不阻塞发布,提示手动设置。
        var justEnabled = false
        var needsManual = false
        if try await pagesEnabled(owner: login) == false {
            do {
                try await enablePages(owner: login, branch: branch)
                justEnabled = true
            } catch {
                needsManual = true
            }
        } else if created {
            // 新建仓库 + Pages 已存在不太可能,但保险起见仍按「刚开启」提示等待。
            justEnabled = true
        }

        return Result(
            pageURL: pageURL,
            isUpdate: isUpdate,
            pagesJustEnabled: justEnabled,
            needsManualPagesSetup: needsManual,
            sanitizationReport: prepared.report
        )
    }

    // MARK: - slug 与安全 URL 构造

    /// 强制执行 `sanitizeSlug`，清洗后若为空则退化为稳定的 `page-<shortHash>`，绝不产出空文件名或路径穿越。
    static func normalizedSlug(_ raw: String, fallbackSeed: String = "") -> String {
        let cleaned = sanitizeSlug(raw)
        if !cleaned.isEmpty { return cleaned }
        let seed = fallbackSeed.isEmpty ? (raw.isEmpty ? "kown-page" : raw) : fallbackSeed
        return "page-\(shortHash(seed))"
    }

    /// 校验 GitHub 用户名合法性（仅允许 1~39 位字母、数字与非首尾连字符，防 host 注入与路径穿越）。
    static func sanitizedOwner(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty, trimmed.count <= 39 else { return nil }
        guard !trimmed.hasPrefix("-"), !trimmed.hasSuffix("-"), !trimmed.contains("--") else { return nil }
        for scalar in trimmed.unicodeScalars {
            let ok = (scalar >= "a" && scalar <= "z") || (scalar >= "0" && scalar <= "9") || scalar == "-"
            if !ok { return nil }
        }
        return trimmed
    }

    /// 基于 `URLComponents` 安全构造 GitHub Pages 公开访问链接，强制清洗 owner 与 slug。
    static func buildSafePageURL(owner: String, slug: String) throws -> String {
        guard let cleanOwner = sanitizedOwner(owner) else {
            throw GitHubError.decoding("无效的 GitHub 用户名")
        }
        let cleanSlug = normalizedSlug(slug, fallbackSeed: owner)
        var components = URLComponents()
        components.scheme = "https"
        components.host = "\(cleanOwner).github.io"
        components.path = "/\(repoName)/pages/\(cleanSlug).html"
        guard let urlString = components.url?.absoluteString else {
            throw GitHubError.decoding("无法构造安全的 Pages 链接")
        }
        return urlString
    }

    // MARK: - 多平台社媒推广短文案一键生成

    /// 一键生成带公开 GitHub Pages 链接的单平台社媒推广导语。
    static func generateSocialPromoCopy(
        platform: SocialPromoPlatform,
        title: String,
        pageURL: String,
        modelCount: Int = 4,
        highlight: String? = nil,
        isBlindBattle: Bool = true
    ) -> SocialPromoCopy {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "多模型 AI 匿名盲测对战"
            : title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanURL = sanitizedPublicShareURL(pageURL)
        let cleanHighlight = highlight?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let count = max(2, modelCount)
        let hookPrefix = isBlindBattle ? "\(count) 个 AI 匿名盲测" : "\(count) 个 AI 深度对比"

        switch platform {
        case .xiaohongshu:
            let headline = isBlindBattle
                ? "🔥 别看名字先盲选！\(count) 个顶流 AI 同题 PK《\(cleanTitle)》"
                : "✨ 一页看懂《\(cleanTitle)》｜\(hookPrefix)精选笔记"
            var bodyLines = [
                isBlindBattle
                    ? "把真实模型名全藏起来了！你先看回答投出一票，点开瞬间翻转揭晓真身，还能生成专属 PNG 评审战绩卡👇"
                    : "用 Kown 一次性对比了 \(count) 家主流模型，整理成可直接划选金句的在线阅读页👇"
            ]
            if !cleanHighlight.isEmpty {
                bodyLines.append("💡 亮点速览：\(cleanHighlight)")
            }
            return SocialPromoCopy(
                platform: platform,
                headline: headline,
                body: bodyLines.joined(separator: "\n"),
                hashtags: ["#AI盲测", "#AI工具分享", "#Kown", "#大模型对比"],
                shareURL: cleanURL
            )

        case .wechatMoments:
            let headline = isBlindBattle
                ? "刚用 Kown 做了场「\(cleanTitle)」\(count) 模型匿名盲测，结果有点出乎意料。"
                : "整理了一份「\(cleanTitle)」的 \(hookPrefix)纪要，分享给关注这个话题的朋友。"
            var body = isBlindBattle
                ? "不看厂商名字纯看回答质量，投完票自动揭晓谁是谁＋耗时对比，来测测你的 AI 眼力准不准："
                : "打开网页可直接阅读完整结论，划选句子还能一键复制金句："
            if !cleanHighlight.isEmpty {
                body = "\(cleanHighlight)｜\(body)"
            }
            return SocialPromoCopy(
                platform: platform,
                headline: headline,
                body: body,
                hashtags: ["#Kown", "#AI盲测"],
                shareURL: cleanURL
            )

        case .weibo:
            let headline = isBlindBattle
                ? "【\(hookPrefix)盲猜谁是谁】\(cleanTitle)"
                : "【\(hookPrefix)精选】\(cleanTitle)"
            let highlightPart = cleanHighlight.isEmpty ? "" : " 核心分歧：\(cleanHighlight)。"
            let body = isBlindBattle
                ? "隐藏全部模型名字同题竞技！\(highlightPart)先盲测投票再一键揭晓真实身份，还能导出你的评审战绩海报，来试试你会 Pick 谁？"
                : "\(highlightPart)完整多模型对比页已上线，支持划选金句直出引文："
            return SocialPromoCopy(
                platform: platform,
                headline: headline,
                body: body,
                hashtags: ["#AI盲测#", "#大模型对比#", "#Kown#"],
                shareURL: cleanURL
            )

        case .xTwitter:
            let headline = isBlindBattle
                ? "Blind-tested \(count) AI models on「\(cleanTitle)」🎭"
                : "Multi-model breakdown on「\(cleanTitle)」✨"
            let highlightPart = cleanHighlight.isEmpty ? "" : " Takeaway: \(cleanHighlight)."
            let body = isBlindBattle
                ? "Vote before revealing which model wrote your favorite answer + generate your PNG scorecard offline.\(highlightPart)"
                : "Clean single-file comparison snapshot with instant quote-copy.\(highlightPart)"
            return SocialPromoCopy(
                platform: platform,
                headline: headline,
                body: body,
                hashtags: ["#AI", "#LLM", "#BlindTest", "#Kown"],
                shareURL: cleanURL
            )

        case .jike:
            let headline = isBlindBattle
                ? "做了一个单文件离线可玩的 \(count) 模型盲测页：《\(cleanTitle)》"
                : "分享一篇多模型对照阅读页：《\(cleanTitle)》"
            var body = isBlindBattle
                ? "打开先看匿名版「一眼看结论」和完整回答，投出你的一票后自动翻转揭晓真身与耗时，底部还能离线生成战绩卡图。"
                : "带阅读时长估算和划词复制金句条，欢迎自取交流。"
            if !cleanHighlight.isEmpty {
                body += "\n一句话看点：\(cleanHighlight)"
            }
            return SocialPromoCopy(
                platform: platform,
                headline: headline,
                body: body,
                hashtags: ["#AI探索", "#Kown"],
                shareURL: cleanURL
            )
        }
    }

    /// 一次性生成全部 5 大社媒平台的推广短文案列表。
    static func generateAllSocialPromoCopies(
        title: String,
        pageURL: String,
        modelCount: Int = 4,
        highlight: String? = nil,
        isBlindBattle: Bool = true
    ) -> [SocialPromoCopy] {
        SocialPromoPlatform.allCases.map { platform in
            generateSocialPromoCopy(
                platform: platform,
                title: title,
                pageURL: pageURL,
                modelCount: modelCount,
                highlight: highlight,
                isBlindBattle: isBlindBattle
            )
        }
    }

    private static func sanitizedPublicShareURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              url.host?.isEmpty == false else {
            return ""
        }
        return trimmed
    }

    private static func regexMatches(_ text: String, pattern: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }

    private static func firstCapture(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else {
            return nil
        }
        return ns.substring(with: match.range(at: 1))
    }

    /// 默认 slug:标题拉丁化(中文 → 拼音)后转小写连字符;拉丁化后没剩下可用字符时退化为短 hash。
    static func defaultSlug(title: String?, fallbackSeed: String) -> String {
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let mutable = NSMutableString(string: title)
            CFStringTransform(mutable, nil, kCFStringTransformToLatin, false)
            CFStringTransform(mutable, nil, kCFStringTransformStripDiacritics, false)
            let latin = sanitizeSlug(mutable as String)
            if !latin.isEmpty { return latin }
        }
        return "artifact-\(shortHash(fallbackSeed))"
    }

    /// 用户输入的 slug 清洗:只留小写字母 / 数字 / 连字符,连续分隔符折叠,最长 60。
    static func sanitizeSlug(_ raw: String) -> String {
        var out = ""
        var lastWasDash = true  // 开头不要连字符
        for scalar in raw.lowercased().unicodeScalars {
            if (scalar >= "a" && scalar <= "z") || (scalar >= "0" && scalar <= "9") {
                out.unicodeScalars.append(scalar)
                lastWasDash = false
            } else if !lastWasDash {
                out.append("-")
                lastWasDash = true
            }
            if out.count >= 60 { break }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return out
    }

    /// 稳定短 hash(SHA256 前 8 位十六进制)— 不用 hashValue,它每次启动都会变。
    static func shortHash(_ seed: String) -> String {
        let digest = SHA256.hash(data: Data(seed.utf8))
        return digest.map { String(format: "%02x", $0) }.joined().prefix(8).lowercased()
    }

    // MARK: - GitHub API（Pages 相关，GitHubClient 没有的部分）

    /// 当前 token 对应的用户名(login)。GET /user
    func currentUserLogin() async throws -> String {
        let (data, resp) = try await URLSession.shared.data(for: request(path: "/user"))
        try check(resp, data)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let login = json["login"] as? String, !login.isEmpty else {
            throw GitHubError.decoding("user 响应缺 login")
        }
        return login
    }

    /// 确保 `kown-pages` 仓库存在;不存在则创建(公开 + auto_init,Pages 需要分支已存在)。
    /// 返回 (是否本次新建, 默认分支)。
    private func ensureRepo(owner: String) async throws -> (created: Bool, branch: String) {
        let (data, resp) = try await URLSession.shared.data(
            for: request(path: "/repos/\(owner)/\(Self.repoName)"))
        if let http = resp as? HTTPURLResponse, http.statusCode == 404 {
            let branch = try await createRepo()
            return (true, branch)
        }
        try check(resp, data)
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        return (false, (json["default_branch"] as? String) ?? "main")
    }

    /// 创建公开仓库 `kown-pages`。POST /user/repos。返回默认分支。
    private func createRepo() async throws -> String {
        var req = request(path: "/user/repos")
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "name": Self.repoName,
            "description": "Kown 发布的 Artifact 页面",
            "private": false,
            "auto_init": true,   // 先有分支,Pages 才能指到它
            "has_issues": false,
            "has_wiki": false,
            "has_projects": false
        ] as [String: Any])
        let (data, resp) = try await URLSession.shared.data(for: req)
        try check(resp, data)
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        return (json["default_branch"] as? String) ?? "main"
    }

    /// Pages 站点是否已开启。GET /repos/{owner}/{repo}/pages,404 = 未开启。
    private func pagesEnabled(owner: String) async throws -> Bool {
        let (data, resp) = try await URLSession.shared.data(
            for: request(path: "/repos/\(owner)/\(Self.repoName)/pages"))
        if let http = resp as? HTTPURLResponse, http.statusCode == 404 { return false }
        try check(resp, data)
        return true
    }

    /// 开启 Pages 站点(源 = 默认分支根目录)。POST /repos/{owner}/{repo}/pages。
    /// 409 = 已开启(并发/缓存),视为成功。
    private func enablePages(owner: String, branch: String) async throws {
        var req = request(path: "/repos/\(owner)/\(Self.repoName)/pages")
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "source": ["branch": branch, "path": "/"]
        ])
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode == 409 { return }
        try check(resp, data)
    }

    // MARK: - 请求 helpers（与 GitHubClient 同款头,但那边是 private 取不到）

    private func request(path: String) -> URLRequest {
        var req = URLRequest(url: URL(string: Self.api + path)!)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        req.setValue("Kown", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 30
        return req
    }

    private func check(_ resp: URLResponse, _ data: Data) throws {
        guard let http = resp as? HTTPURLResponse else { return }
        guard !(200..<300).contains(http.statusCode) else { return }
        let body = String(data: data, encoding: .utf8) ?? ""
        throw GitHubError.http(status: http.statusCode, body: String(body.prefix(300)))
    }

    /// 把底层错误翻译成给用户看的中文提示。
    static func friendlyMessage(for error: Error) -> String {
        if let gh = error as? GitHubError {
            switch gh {
            case .http(let status, _):
                switch status {
                case 401: return "GitHub 授权已失效,请到 设置 → GitHub 重新连接"
                case 403: return "没有权限操作该仓库(token 权限不足或触发了限流),稍后重试或重新连接 GitHub"
                case 404: return "仓库不存在或无权访问,请检查 GitHub 账号状态"
                case 422: return "GitHub 拒绝了请求(参数无效),请换一个文件名再试"
                default:  return gh.localizedDescription
                }
            default:
                return gh.localizedDescription
            }
        }
        if (error as? URLError) != nil {
            return "网络请求失败,请检查网络后重试"
        }
        return error.localizedDescription
    }
}

// MARK: - 已发布 slug 记忆

/// 记住每个 artifact 上次发布用的 slug(UserDefaults),
/// 再次发布同一 artifact 时默认覆盖同一页面(更新)而不是另开新页。
enum ArtifactPublishMemory {
    private static let defaultsKey = "kown.artifactPublishedSlugs"

    /// 该 artifact 上次发布的 slug;没发布过返回 nil。
    static func slug(for artifactKey: String) -> String? {
        let map = UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String]
        return map?[artifactKey]
    }

    /// 记录该 artifact 本次发布的 slug。
    static func remember(slug: String, for artifactKey: String) {
        var map = (UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String]) ?? [:]
        map[artifactKey] = slug
        UserDefaults.standard.set(map, forKey: defaultsKey)
    }
}
