import Foundation

/// 强化版导出与社媒隐私脱敏器：
/// 在 `ExportSanitizer`（手机号 / 邮箱 / 身份证 / 银行卡 / 人名 / 常规 API Key）基础上，
/// 额外拦截本地用户路径（`/Users/...`、`/home/...`、`C:\Users\...`）、私钥证书块、JWT、Bearer/Basic 令牌、
/// Slack / AWS / GitHub 扩展 Token / Tavily / Perplexity / HuggingFace 密钥及键值赋值敏感串，
/// 防止 HTML 导出、互动对战页与社媒草稿外发时泄露开发环境隐私。
enum SocialExportRedactor {

    private struct ExtraRule: Sendable {
        let pattern: String
        let category: String
        let prefix: String
        let replacementFormat: (@Sendable (String, String) -> String)?
    }

    private static let extraRules: [ExtraRule] = [
        // 1. PEM 私钥块（先于单行规则匹配，避免跨行残留）
        ExtraRule(
            pattern: #"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----"#,
            category: "密钥",
            prefix: "私密证书",
            replacementFormat: nil
        ),
        // 2. JWT 三段式令牌 (eyJ...)
        ExtraRule(
            pattern: #"\beyJ[A-Za-z0-9_\-]{10,}\.eyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{8,}\b"#,
            category: "密钥",
            prefix: "令牌",
            replacementFormat: nil
        ),
        // 3. Authorization Bearer / Basic 令牌
        ExtraRule(
            pattern: #"(?i)\b(?:Bearer|Basic)\s+[A-Za-z0-9._\-+/=]{16,}"#,
            category: "密钥",
            prefix: "令牌",
            replacementFormat: nil
        ),
        // 4. 云服务与第三方扩展 Token（AWS / Slack / GitHub OAuth / Tavily / Perplexity / HuggingFace / Stripe）
        ExtraRule(
            pattern: #"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"#,
            category: "密钥",
            prefix: "密钥",
            replacementFormat: nil
        ),
        ExtraRule(
            pattern: #"\bxox[baprs]-[A-Za-z0-9\-]{12,}\b"#,
            category: "密钥",
            prefix: "密钥",
            replacementFormat: nil
        ),
        ExtraRule(
            pattern: #"\b(?:gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}\b"#,
            category: "密钥",
            prefix: "密钥",
            replacementFormat: nil
        ),
        ExtraRule(
            pattern: #"\b(?:tvly|pplx|rk_live|sk_live|pk_live)_[A-Za-z0-9_\-]{14,}\b|\b(?:tvly|pplx)-[A-Za-z0-9_\-]{14,}\b|\bhf_[A-Za-z0-9]{20,}\b"#,
            category: "密钥",
            prefix: "密钥",
            replacementFormat: nil
        ),
        // 5. 常见配置文件敏感键值（api_key=... / access_token=... / client_secret=...）
        ExtraRule(
            pattern: #"(?i)\b(?:api[_-]?key|access[_-]?token|refresh[_-]?token|client[_-]?secret|private[_-]?key)\s*[:=]\s*["']?[A-Za-z0-9_\-./+=]{14,}["']?"#,
            category: "密钥",
            prefix: "密钥",
            replacementFormat: { matched, placeholder in
                if let sepRange = matched.range(of: #"[:=]"#, options: .regularExpression) {
                    let head = matched[..<sepRange.upperBound]
                    return "\(head) \(placeholder)"
                }
                return placeholder
            }
        ),
        // 6. 本地用户目录绝对路径（macOS /Users/<user>/..., Linux /home/<user>/..., Windows C:\Users\<user>\...）
        ExtraRule(
            pattern: #"/(?:Users|home)/[A-Za-z0-9._\-]+(?:/[^\s"'<>|)\]}，。；：、]+)?"#,
            category: "本地路径",
            prefix: "本地路径",
            replacementFormat: { _, placeholder in
                "~/\(placeholder)"
            }
        ),
        ExtraRule(
            pattern: #"[A-Za-z]:\\Users\\[A-Za-z0-9._\-]+(?:\\[^\s"'<>|)\]}，。；：、]+)?"#,
            category: "本地路径",
            prefix: "本地路径",
            replacementFormat: { _, placeholder in
                "C:\\Users\\\(placeholder)"
            }
        )
    ]

    /// 对单段文本执行 `ExportSanitizer` + 强化私密路径/令牌/私钥脱敏。
    static func sanitize(
        _ text: String,
        options: ExportSanitizationOptions = .safeDefault
    ) -> ExportSanitizationResult {
        guard options.enabled else {
            return ExportSanitizationResult(text: text, report: .bypassed)
        }
        guard !text.isEmpty else {
            return ExportSanitizationResult(text: text, report: .clean)
        }
        var extraMap: [String: String] = [:]
        var aggregate = ExportSanitizationReport.clean
        var working = text

        if options.redactSecrets {
            let hardened = redactExtendedSecretsAndPaths(in: working, tokenMap: &extraMap)
            working = hardened.text
            aggregate.merge(hardened.report)
        }

        let base = ExportSanitizer.sanitize(working, options: options)
        aggregate.merge(base.report)
        return ExportSanitizationResult(text: base.text, report: aggregate)
    }

    /// 仅扫描文本是否包含基础 PII/密钥 或 扩展私密路径/令牌。
    static func inspect(
        _ text: String,
        options: ExportSanitizationOptions = .safeDefault
    ) -> ExportSanitizationReport {
        sanitize(text, options: options).report
    }

    /// 对整个 `Conversation` 执行 `ExportSanitizer` + 扩展私密路径/令牌/私钥全字段脱敏。
    static func sanitizeConversation(
        _ conversation: Conversation,
        options: ExportSanitizationOptions = .safeDefault
    ) -> (conversation: Conversation, report: ExportSanitizationReport) {
        guard options.enabled else {
            return (conversation, .bypassed)
        }
        let (baseSafe, baseReport) = ExportSanitizer.sanitizeConversation(conversation, options: options)
        guard options.redactSecrets else {
            return (baseSafe, baseReport)
        }

        var tokenMap: [String: String] = [:]
        var aggregate = baseReport

        func harden(_ input: String) -> String {
            guard !input.isEmpty else { return input }
            let res = redactExtendedSecretsAndPaths(in: input, tokenMap: &tokenMap)
            aggregate.merge(res.report)
            return res.text
        }

        func hardenOptional(_ input: String?) -> String? {
            guard let input else { return nil }
            return harden(input)
        }

        var copy = baseSafe
        copy.title = harden(copy.title)
        copy.contextSummary = hardenOptional(copy.contextSummary)
        copy.compressedContextSummary = hardenOptional(copy.compressedContextSummary)
        copy.systemPrompt = hardenOptional(copy.systemPrompt)
        copy.tags = copy.tags.map { harden($0) }

        copy.turns = copy.turns.map { turn in
            var t = turn
            t.prompt = harden(t.prompt)
            t.systemPrompt = harden(t.systemPrompt)
            t.responses = t.responses.mapValues { harden($0) }
            t.errors = t.errors.mapValues { harden($0) }
            t.chairSummary = hardenOptional(t.chairSummary)
            t.chairError = hardenOptional(t.chairError)
            t.summaryText = hardenOptional(t.summaryText)
            t.summaryError = hardenOptional(t.summaryError)
            t.routeNote = hardenOptional(t.routeNote)

            if let reasoning = t.reasoningByProvider {
                t.reasoningByProvider = reasoning.mapValues { harden($0) }
            }
            if var votes = t.councilVotes {
                votes.rationale = harden(votes.rationale)
                t.councilVotes = votes
            }
            if var verdict = t.compareVerdict {
                verdict.rationale = harden(verdict.rationale)
                t.compareVerdict = verdict
            }
            if var analysis = t.consensusAnalysis {
                analysis.agreements = analysis.agreements.map { harden($0) }
                analysis.disagreements = analysis.disagreements.map { harden($0) }
                if let points = analysis.disagreementPoints {
                    analysis.disagreementPoints = points.map { pt in
                        ConsensusDisagreement(
                            point: harden(pt.point),
                            positions: pt.positions.map {
                                ConsensusDisagreement.Position(model: $0.model, stance: harden($0.stance))
                            }
                        )
                    }
                }
                t.consensusAnalysis = analysis
            }
            if var synth = t.synthesizedConclusion {
                synth.text = harden(synth.text)
                synth.rationale = harden(synth.rationale)
                t.synthesizedConclusion = synth
            }
            if var rev = t.selfRevision {
                rev.critique = harden(rev.critique)
                rev.revised = harden(rev.revised)
                t.selfRevision = rev
            }
            if var fc = t.factCheck {
                fc.claims = fc.claims.map { c in
                    FactCheckResult.Claim(
                        claim: harden(c.claim),
                        verdict: c.verdict,
                        note: harden(c.note),
                        sources: c.sources
                    )
                }
                t.factCheck = fc
            }
            if var rt = t.redTeamResult {
                rt.verdict = harden(rt.verdict)
                rt.attacks = rt.attacks.map { a in
                    RedTeamResult.Attack(
                        claim: harden(a.claim),
                        kind: a.kind,
                        attack: harden(a.attack),
                        defense: harden(a.defense),
                        resolution: a.resolution
                    )
                }
                t.redTeamResult = rt
            }
            if var relay = t.relayResult {
                relay.stages = relay.stages.map { s in
                    var stage = s
                    stage.text = harden(stage.text)
                    stage.error = hardenOptional(stage.error)
                    return stage
                }
                t.relayResult = relay
            }
            if let rounds = t.debateRounds {
                t.debateRounds = rounds.map { round in
                    var r = round
                    r.title = harden(r.title)
                    r.responses = r.responses.mapValues { harden($0) }
                    r.errors = r.errors.mapValues { harden($0) }
                    return r
                }
            }
            if let tRounds = t.tournamentRounds {
                t.tournamentRounds = tRounds.map { round in
                    var r = round
                    r.title = harden(r.title)
                    r.matches = r.matches.map { match in
                        var m = match
                        m.rationale = harden(m.rationale)
                        m.error = hardenOptional(m.error)
                        return m
                    }
                    return r
                }
            }
            return t
        }

        return (copy, aggregate)
    }

    private static func redactExtendedSecretsAndPaths(
        in text: String,
        tokenMap: inout [String: String]
    ) -> ExportSanitizationResult {
        var working = text
        var counts: [String: Int] = [:]

        for rule in extraRules {
            guard let regex = try? NSRegularExpression(pattern: rule.pattern, options: []) else { continue }
            let ns = working as NSString
            let matches = regex.matches(in: working, options: [], range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { continue }

            let mutable = NSMutableString(string: working)
            var hits = 0
            for match in matches.reversed() {
                let range = match.range
                guard range.length > 0 else { continue }
                let raw = ns.substring(with: range)
                // 避免重复替换已经生成的占位符
                if raw.contains("[\(rule.prefix)") { continue }
                let placeholder: String
                if let existing = tokenMap[raw] {
                    placeholder = existing
                } else {
                    let index = tokenMap.count + 1
                    placeholder = "[\(rule.prefix)\(index)]"
                    tokenMap[raw] = placeholder
                }
                let replacement = rule.replacementFormat?(raw, placeholder) ?? placeholder
                mutable.replaceCharacters(in: range, with: replacement)
                hits += 1
            }
            if hits > 0 {
                working = mutable as String
                counts[rule.category, default: 0] += hits
            }
        }

        let total = counts.values.reduce(0, +)
        return ExportSanitizationResult(
            text: working,
            report: ExportSanitizationReport(
                totalHits: total,
                countsByCategory: counts,
                sanitizationEnabled: true
            )
        )
    }
}

/// 社媒分享预览卡元数据（OpenGraph / Twitter Card）。
struct SocialShareMetadata: Equatable, Sendable {
    var title: String
    var description: String
    var type: String
    var siteName: String
    var url: String?
    var imageURL: String?
    var twitterCard: String
    var locale: String

    init(
        title: String,
        description: String,
        type: String = "article",
        siteName: String = "Kown",
        url: String? = nil,
        imageURL: String? = nil,
        twitterCard: String = "summary_large_image",
        locale: String = "zh_CN"
    ) {
        self.title = title
        self.description = description
        self.type = type
        self.siteName = siteName
        self.url = url
        self.imageURL = imageURL
        self.twitterCard = twitterCard
        self.locale = locale
    }

    /// 从已脱敏的 `Conversation` 自动提炼适合微信 / X / Discord / Telegram 预览卡的摘要元数据。
    static func derive(
        from conversation: Conversation,
        isBattle: Bool,
        canonicalURL: String? = nil,
        imageURL: String? = nil
    ) -> SocialShareMetadata {
        let trimmedTitle = conversation.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseTitle = trimmedTitle.isEmpty
            ? (isBattle ? "Kown 多模型对战分享" : "Kown 对话")
            : trimmedTitle
        let fullTitle = isBattle ? "\(baseTitle) · Kown 互动对战" : baseTitle

        var modelNames: [String] = []
        var seen = Set<String>()
        for turn in conversation.turns {
            let ids = turn.panelOrder.isEmpty ? Array(turn.responses.keys).sorted() : turn.panelOrder
            for pid in ids {
                let name = turn.providerSnapshot[pid]?.displayName ?? String(pid.prefix(8))
                if !name.isEmpty, seen.insert(name).inserted {
                    modelNames.append(name)
                }
            }
        }

        let firstPrompt = conversation.turns.first?.prompt
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanPrompt = compactPlainText(firstPrompt, maxLength: 72)

        let description: String
        if isBattle {
            let count = max(modelNames.count, 1)
            let lead = "\(count) 个 AI 匿名盲测对决（\(conversation.mode.localizedDisplayName)模式）"
            if cleanPrompt.isEmpty {
                description = "\(lead) · 先盲测投票猜谁是谁，再一键揭晓真实模型与评审结论。"
            } else {
                description = "\(lead)：「\(cleanPrompt)」· 来投票猜猜你最喜欢哪家 AI！"
            }
        } else {
            let conclusionRaw = conversation.turns.last?.synthesizedConclusion?.text
                ?? conversation.turns.last?.chairSummary
                ?? conversation.turns.last?.summaryText
                ?? conversation.turns.last?.responses.values.first
                ?? ""
            let cleanConclusion = compactPlainText(conclusionRaw, maxLength: 80)
            if !cleanPrompt.isEmpty && !cleanConclusion.isEmpty {
                description = "问：\(cleanPrompt) · 摘要：\(cleanConclusion)"
            } else if !cleanPrompt.isEmpty {
                description = "Kown \(conversation.mode.localizedDisplayName)对话记录：\(cleanPrompt)"
            } else {
                description = "由 Kown 导出的多模型\(conversation.mode.localizedDisplayName)对话快照（共 \(conversation.turns.count) 轮）。"
            }
        }

        return SocialShareMetadata(
            title: compactPlainText(fullTitle, maxLength: 90),
            description: compactPlainText(description, maxLength: 160),
            type: isBattle ? "website" : "article",
            siteName: "Kown",
            url: canonicalURL,
            imageURL: imageURL,
            twitterCard: (imageURL?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? "summary_large_image"
                : "summary",
            locale: "zh_CN"
        )
    }

    /// 渲染安全转义后的 OpenGraph 与 Twitter Card `<meta>` 标签块。
    func renderMetaTags() -> String {
        let escTitle = MiniMarkdown.escapeAttribute(title)
        let escDesc = MiniMarkdown.escapeAttribute(description)
        let escType = MiniMarkdown.escapeAttribute(type.isEmpty ? "article" : type)
        let escSite = MiniMarkdown.escapeAttribute(siteName.isEmpty ? "Kown" : siteName)
        let escLocale = MiniMarkdown.escapeAttribute(locale.isEmpty ? "zh_CN" : locale)
        let escTwitterCard = MiniMarkdown.escapeAttribute(twitterCard.isEmpty ? "summary" : twitterCard)

        var lines: [String] = [
            "<meta name=\"description\" content=\"\(escDesc)\">",
            "<meta property=\"og:title\" content=\"\(escTitle)\">",
            "<meta property=\"og:description\" content=\"\(escDesc)\">",
            "<meta property=\"og:type\" content=\"\(escType)\">",
            "<meta property=\"og:site_name\" content=\"\(escSite)\">",
            "<meta property=\"og:locale\" content=\"\(escLocale)\">"
        ]

        if let safeURL = Self.sanitizedHTTPURL(url) {
            let escURL = MiniMarkdown.escapeAttribute(safeURL)
            lines.append("<meta property=\"og:url\" content=\"\(escURL)\">")
            lines.append("<link rel=\"canonical\" href=\"\(escURL)\">")
        }

        if let safeImage = Self.sanitizedHTTPURL(imageURL) {
            let escImage = MiniMarkdown.escapeAttribute(safeImage)
            lines.append("<meta property=\"og:image\" content=\"\(escImage)\">")
        }

        lines.append("<meta name=\"twitter:card\" content=\"\(escTwitterCard)\">")
        lines.append("<meta name=\"twitter:title\" content=\"\(escTitle)\">")
        lines.append("<meta name=\"twitter:description\" content=\"\(escDesc)\">")

        if let safeImage = Self.sanitizedHTTPURL(imageURL) {
            let escImage = MiniMarkdown.escapeAttribute(safeImage)
            lines.append("<meta name=\"twitter:image\" content=\"\(escImage)\">")
        }

        return lines.joined(separator: "\n")
    }

    private static func sanitizedHTTPURL(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let parsed = URL(string: trimmed),
              let scheme = parsed.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              parsed.host?.isEmpty == false else {
            return nil
        }
        return trimmed
    }

    private static func compactPlainText(_ raw: String, maxLength: Int) -> String {
        let stripped = GlanceVerdictExtractor.stripMarkdown(raw)
        let collapsed = stripped
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .components(separatedBy: .whitespaces)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard collapsed.count > maxLength, maxLength > 1 else { return collapsed }
        return String(collapsed.prefix(maxLength - 1)) + "…"
    }
}

/// 阅读时长与字数统计。
struct HTMLReadingStats: Equatable, Sendable {
    let characterCount: Int
    let cjkCount: Int
    let latinWordCount: Int
    let estimatedMinutes: Int

    var badgeText: String {
        "⏱️ 约 \(estimatedMinutes) 分钟阅读 · \(characterCount) 字"
    }
}

/// 把会话导出成**自包含、可离线打开**的只读 HTML 快照,用于分享。
///
/// - 不依赖任何外部 CDN / JS:CSS 内联,Markdown 在导出时就转成 HTML(`MiniMarkdown`)。
/// - 复用 `ConversationExporter.markdown(for:)` 产出的 Markdown 作为正文源,保证与其它导出口径一致
///   (会话头部、逐轮排版、投票表格都沿用同一份渲染)。
/// - 纯函数,不依赖 view / viewModel。
enum HTMLExporter {

    /// 严格离线防 XSS CSP 护栏：允许内置阅读交互受控脚本与内联样式，禁止任意外链加载与网络外泄。
    static let contentSecurityPolicy =
        "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src data: blob:; font-src 'self' data:; connect-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none';"

    /// 估算对话正文阅读时长与字数（中文约 380 字/分，英文约 220 词/分，最少 1 分钟）。
    static func estimateReadingStats(for markdown: String) -> HTMLReadingStats {
        let plain = GlanceVerdictExtractor.stripMarkdown(markdown)
        var cjk = 0
        var latinWords = 0
        var inLatinWord = false
        var nonSpaceChars = 0

        for scalar in plain.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                inLatinWord = false
                continue
            }
            nonSpaceChars += 1
            let v = scalar.value
            let isCJK = (0x4E00...0x9FFF).contains(v)
                || (0x3400...0x4DBF).contains(v)
                || (0x3040...0x30FF).contains(v)
                || (0xAC00...0xD7AF).contains(v)
            if isCJK {
                cjk += 1
                inLatinWord = false
            } else if CharacterSet.alphanumerics.contains(scalar) {
                if !inLatinWord {
                    latinWords += 1
                    inLatinWord = true
                }
            } else {
                inLatinWord = false
            }
        }

        let minutesRaw = (Double(cjk) / 380.0) + (Double(latinWords) / 220.0)
        let estimated = max(1, Int(ceil(minutesRaw)))
        return HTMLReadingStats(
            characterCount: nonSpaceChars,
            cjkCount: cjk,
            latinWordCount: latinWords,
            estimatedMinutes: estimated
        )
    }

    /// 整会话 → 完整 HTML 文档字符串（默认经 SafeShare 自动脱敏保护）。
    static func html(
        for conversation: Conversation,
        sanitization: ExportSanitizationOptions = ExportSanitizer.defaultOptions
    ) -> String {
        htmlWithReport(for: conversation, sanitization: sanitization).text
    }

    /// 整会话 → 完整 HTML 文档字符串（支持自定义 OpenGraph / Twitter Card 社媒元数据）。
    static func html(
        for conversation: Conversation,
        sanitization: ExportSanitizationOptions = ExportSanitizer.defaultOptions,
        shareMetadata: SocialShareMetadata
    ) -> String {
        htmlWithReport(for: conversation, sanitization: sanitization, shareMetadata: shareMetadata).text
    }

    /// 整会话 → 完整 HTML 文档 + SafeShare 脱敏统计报告。
    static func htmlWithReport(
        for conversation: Conversation,
        sanitization: ExportSanitizationOptions = ExportSanitizer.defaultOptions
    ) -> ExportSanitizationResult {
        renderHTMLWithReport(for: conversation, sanitization: sanitization, customMetadata: nil)
    }

    /// 整会话 → 完整 HTML 文档 + SafeShare 脱敏统计报告（支持自定义社媒预览卡元数据）。
    static func htmlWithReport(
        for conversation: Conversation,
        sanitization: ExportSanitizationOptions = ExportSanitizer.defaultOptions,
        shareMetadata: SocialShareMetadata
    ) -> ExportSanitizationResult {
        renderHTMLWithReport(for: conversation, sanitization: sanitization, customMetadata: shareMetadata)
    }

    private static func renderHTMLWithReport(
        for conversation: Conversation,
        sanitization: ExportSanitizationOptions,
        customMetadata: SocialShareMetadata?
    ) -> ExportSanitizationResult {
        let (safeConv, initialReport) = SocialExportRedactor.sanitizeConversation(conversation, options: sanitization)
        var report = initialReport
        let title = safeConv.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeTitle = title.isEmpty ? "Kown 对话" : title
        // 已在上方对整会话统一脱敏，避免二次重复扫描。
        let markdownText = ConversationExporter.markdown(for: safeConv, sanitization: .disabled)
        let readingStats = estimateReadingStats(for: markdownText)
        let bodyHTML = MiniMarkdown.toHTML(markdownText)
        var resolvedMeta = customMetadata ?? SocialShareMetadata.derive(from: safeConv, isBattle: false)
        if customMetadata != nil, sanitization.enabled {
            let cleanTitle = SocialExportRedactor.sanitize(resolvedMeta.title, options: sanitization)
            let cleanDesc = SocialExportRedactor.sanitize(resolvedMeta.description, options: sanitization)
            resolvedMeta.title = cleanTitle.text
            resolvedMeta.description = cleanDesc.text
            report.merge(cleanTitle.report)
            report.merge(cleanDesc.report)
        }
        let doc = document(
            title: safeTitle,
            bodyHTML: bodyHTML,
            sanitizationReport: report,
            socialMeta: resolvedMeta,
            readingStats: readingStats,
            modeLabel: "\(safeConv.mode.localizedDisplayName) · \(safeConv.turns.count) 轮"
        )
        return ExportSanitizationResult(text: doc, report: report)
    }

    /// 建议文件名(`.html`)。
    static func suggestedFileName(for conversation: Conversation) -> String {
        let raw = conversation.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = raw.isEmpty ? "Conversation" : raw
        let illegal = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let safe = cleaned.components(separatedBy: illegal).joined(separator: "-")
        let trimmed = safe.count > 80 ? String(safe.prefix(80)) : safe
        return "\(trimmed).html"
    }

    // MARK: - 文档外壳

    private static func document(
        title: String,
        bodyHTML: String,
        sanitizationReport: ExportSanitizationReport = .clean,
        socialMeta: SocialShareMetadata? = nil,
        readingStats: HTMLReadingStats? = nil,
        modeLabel: String? = nil
    ) -> String {
        let escTitle = MiniMarkdown.escape(title)
        let escTitleAttr = MiniMarkdown.escapeAttribute(title)
        let meta = socialMeta ?? SocialShareMetadata(
            title: title,
            description: "由 Kown 导出的只读对话快照。"
        )
        let stats = readingStats ?? estimateReadingStats(for: bodyHTML)
        let modeBadgeHTML: String
        if let modeLabel, !modeLabel.isEmpty {
            modeBadgeHTML = "<span class=\"kown-pill kown-pill-mode\">\(MiniMarkdown.escape(modeLabel))</span>"
        } else {
            modeBadgeHTML = ""
        }
        let safeBadgeHTML = "<span class=\"kown-pill kown-pill-safe\">\(MiniMarkdown.escape(sanitizationReport.summaryText))</span>"
        let footerNote = sanitizationReport.hasSensitiveContent
            ? "由 <strong>Kown</strong> 导出 · 只读快照 · \(MiniMarkdown.escape(sanitizationReport.summaryText))"
            : "由 <strong>Kown</strong> 导出 · 只读快照"
        let safeReaderScript = MiniMarkdown.safeInlineScript(quoteBarScript)
        let scriptSig = GitHubPagesPublisher.scriptIntegrityToken(for: safeReaderScript)
        return """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="\(contentSecurityPolicy)">
        <meta name="generator" content="Kown">
        <title>\(escTitle)</title>
        \(meta.renderMetaTags())
        <style>
        \(css)
        </style>
        </head>
        <body data-doc-title="\(escTitleAttr)">
        <main class="kown-doc">
        <aside class="kown-reading-bar" aria-label="阅读信息与社媒金句提示">
          <span class="kown-pill kown-pill-read" data-reading-minutes="\(stats.estimatedMinutes)" data-char-count="\(stats.characterCount)">\(MiniMarkdown.escape(stats.badgeText))</span>
          \(modeBadgeHTML)
          \(safeBadgeHTML)
          <span class="kown-pill kown-pill-tip">✨ 划选金句一键复制引文</span>
        </aside>
        \(bodyHTML)
        <footer class="kown-footer">\(footerNote)</footer>
        </main>
        <div id="kown-quote-bar" class="kown-quote-bar" role="toolbar" aria-label="选中金句快捷复制条" hidden>
          <button type="button" class="kown-quote-btn" data-quote-action="copy">✂️ 复制金句</button>
          <button type="button" class="kown-quote-btn kown-quote-btn-accent" data-quote-action="social">📣 复制社媒引文</button>
        </div>
        <div id="kown-quote-toast" class="kown-quote-toast" role="status" aria-live="polite" hidden></div>
        <script data-kown-builtin="reader" data-kown-sig="\(scriptSig)">
        \(safeReaderScript)
        </script>
        </body>
        </html>
        """
    }

    private static let css = """
    :root { color-scheme: light dark; }
    * { box-sizing: border-box; }
    body {
      margin: 0; padding: 0;
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", "PingFang SC", "Hiragino Sans GB", "Microsoft YaHei", sans-serif;
      line-height: 1.7; color: #1d1d1f; background: #f5f5f7;
      -webkit-font-smoothing: antialiased;
    }
    .kown-doc {
      max-width: 820px; margin: 0 auto; padding: 40px 24px 80px;
    }
    .kown-reading-bar {
      display: flex; flex-wrap: wrap; align-items: center; gap: 8px;
      margin: 0 0 22px; padding: 10px 14px; border-radius: 14px;
      background: rgba(120, 120, 128, 0.08); border: 1px solid rgba(120, 120, 128, 0.16);
    }
    .kown-pill {
      display: inline-flex; align-items: center; font-size: 12px; font-weight: 700;
      padding: 3px 10px; border-radius: 999px; line-height: 1.4;
    }
    .kown-pill-read { background: rgba(37, 99, 235, 0.12); color: #1d4ed8; }
    .kown-pill-mode { background: rgba(120, 120, 128, 0.12); color: #3f3f46; }
    .kown-pill-safe { background: rgba(16, 185, 129, 0.14); color: #047857; }
    .kown-pill-tip { margin-left: auto; color: #6b7280; font-weight: 600; font-size: 11px; }
    .kown-quote-bar {
      position: fixed; z-index: 9990; display: inline-flex; align-items: center; gap: 6px;
      padding: 6px 8px; border-radius: 999px;
      background: #111827; color: #f9fafb;
      box-shadow: 0 12px 30px rgba(0, 0, 0, 0.28);
      border: 1px solid rgba(255, 255, 255, 0.14);
    }
    .kown-quote-bar[hidden], .kown-quote-toast[hidden] { display: none !important; }
    .kown-quote-btn {
      border: none; background: rgba(255, 255, 255, 0.12); color: #f9fafb;
      padding: 5px 11px; border-radius: 999px; font-size: 12px; font-weight: 700; cursor: pointer;
    }
    .kown-quote-btn:hover { background: rgba(255, 255, 255, 0.22); }
    .kown-quote-btn-accent { background: #2563eb; color: #fff; }
    .kown-quote-btn-accent:hover { background: #1d4ed8; }
    .kown-quote-toast {
      position: fixed; left: 50%; bottom: 26px; transform: translateX(-50%); z-index: 9995;
      background: #0f172a; color: #f8fafc; padding: 8px 16px; border-radius: 999px;
      font-size: 13px; font-weight: 700; box-shadow: 0 10px 26px rgba(0, 0, 0, 0.25);
    }
    h1 { font-size: 1.9em; font-weight: 800; margin: 0.2em 0 0.6em; letter-spacing: -0.01em; }
    h2 { font-size: 1.35em; font-weight: 700; margin: 1.8em 0 0.5em; padding-top: 0.4em; }
    h3 { font-size: 1.12em; font-weight: 700; margin: 1.4em 0 0.4em; color: #0a5; }
    h3, h4 { color: inherit; }
    h4 { font-size: 1.0em; font-weight: 700; margin: 1.1em 0 0.3em; }
    p { margin: 0.6em 0; }
    a { color: #06c; text-decoration: none; }
    a:hover { text-decoration: underline; }
    ul, ol { margin: 0.5em 0; padding-left: 1.5em; }
    li { margin: 0.25em 0; }
    code {
      font-family: "SF Mono", ui-monospace, SFMono-Regular, Menlo, monospace;
      font-size: 0.88em; background: rgba(135,131,120,0.16);
      padding: 0.15em 0.4em; border-radius: 5px;
    }
    pre {
      background: #1e1e23; color: #e6e6e6; padding: 14px 16px;
      border-radius: 12px; overflow-x: auto; font-size: 0.85em; line-height: 1.55;
    }
    pre code { background: none; padding: 0; color: inherit; }
    blockquote {
      margin: 0.8em 0; padding: 0.4em 1em; border-left: 3px solid #c7c7cc;
      color: #555; background: rgba(120,120,128,0.06); border-radius: 0 8px 8px 0;
    }
    hr { border: none; border-top: 1px solid rgba(120,120,128,0.25); margin: 1.6em 0; }
    table { border-collapse: collapse; width: 100%; margin: 0.8em 0; font-size: 0.92em; }
    th, td { border: 1px solid rgba(120,120,128,0.3); padding: 7px 10px; text-align: left; }
    th { background: rgba(120,120,128,0.1); font-weight: 700; }
    strong { font-weight: 700; }
    .kown-footer {
      margin-top: 3em; padding-top: 1.2em; border-top: 1px solid rgba(120,120,128,0.2);
      color: #8a8a8e; font-size: 0.82em; text-align: center;
    }
    @media (prefers-color-scheme: dark) {
      body { color: #f5f5f7; background: #1c1c1e; }
      blockquote { color: #b0b0b5; }
      a { color: #6cf; }
      th { background: rgba(120,120,128,0.18); }
      .kown-pill-read { background: rgba(96, 165, 250, 0.18); color: #93c5fd; }
      .kown-pill-mode { background: rgba(148, 163, 184, 0.16); color: #cbd5e1; }
      .kown-pill-safe { background: rgba(52, 211, 153, 0.16); color: #6ee7b7; }
      .kown-pill-tip { color: #94a3b8; }
    }
    """

    private static let quoteBarScript = """
    (function() {
      const bar = document.getElementById('kown-quote-bar');
      const toast = document.getElementById('kown-quote-toast');
      const doc = document.querySelector('.kown-doc');
      if (!bar || !doc) return;
      const docTitle = document.body.dataset.docTitle || document.title || 'Kown 对话';
      let currentQuote = '';
      let toastTimer = null;

      function showToast(msg) {
        if (!toast) return;
        toast.textContent = msg;
        toast.hidden = false;
        if (toastTimer) clearTimeout(toastTimer);
        toastTimer = setTimeout(() => { toast.hidden = true; }, 2200);
      }

      async function copyText(text) {
        if (navigator.clipboard && navigator.clipboard.writeText) {
          try {
            await navigator.clipboard.writeText(text);
            return true;
          } catch (_) {}
        }
        const ta = document.createElement('textarea');
        ta.value = text;
        ta.style.position = 'fixed';
        ta.style.opacity = '0';
        document.body.appendChild(ta);
        ta.select();
        let ok = false;
        try { ok = document.execCommand('copy'); } catch (_) {}
        document.body.removeChild(ta);
        return ok;
      }

      function updateSelectionBar() {
        const sel = window.getSelection ? window.getSelection() : null;
        if (!sel || sel.isCollapsed || sel.rangeCount === 0) {
          bar.hidden = true;
          currentQuote = '';
          return;
        }
        const text = String(sel.toString() || '').trim().replace(/\\s+/g, ' ');
        if (text.length < 4) {
          bar.hidden = true;
          currentQuote = '';
          return;
        }
        const range = sel.getRangeAt(0);
        if (!doc.contains(range.commonAncestorContainer)) {
          bar.hidden = true;
          currentQuote = '';
          return;
        }
        currentQuote = text.length > 240 ? (text.slice(0, 239) + '…') : text;
        const rect = range.getBoundingClientRect();
        const barW = 240;
        const left = Math.max(12, Math.min(window.innerWidth - barW - 12, rect.left + rect.width / 2 - barW / 2));
        const top = Math.max(12, rect.top - 48);
        bar.style.left = Math.round(left) + 'px';
        bar.style.top = Math.round(top) + 'px';
        bar.hidden = false;
      }

      document.addEventListener('mouseup', () => setTimeout(updateSelectionBar, 10));
      document.addEventListener('keyup', () => setTimeout(updateSelectionBar, 10));
      document.addEventListener('selectionchange', () => {
        const sel = window.getSelection ? window.getSelection() : null;
        if (!sel || sel.isCollapsed) {
          bar.hidden = true;
          currentQuote = '';
        }
      });

      bar.querySelectorAll('[data-quote-action]').forEach(btn => {
        btn.addEventListener('mousedown', e => e.preventDefault());
        btn.addEventListener('click', async () => {
          if (!currentQuote) return;
          const action = btn.dataset.quoteAction;
          const payload = action === 'social'
            ? ('「' + currentQuote + '」\\n—— 摘自 Kown《' + docTitle + '》 #Kown #AI对比')
            : ('「' + currentQuote + '」—— 摘自《' + docTitle + '》 · Kown');
          const ok = await copyText(payload);
          showToast(ok ? (action === 'social' ? '✅ 已复制社媒引文' : '✅ 已复制选中金句') : '⚠️ 复制失败，请手动复制');
          bar.hidden = true;
        });
      });
    })();
    """
}

/// 极简 Markdown → HTML 转换器(零依赖、离线)。
/// 覆盖 Kown 导出用到的语法:标题、列表、引用、分隔线、表格、代码块/行内代码、粗体/斜体、链接、段落。
/// 不追求 CommonMark 完备,只求把模型回答 + 导出 Markdown 渲染得干净可读。
enum MiniMarkdown {

    static func toHTML(_ markdown: String) -> String {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var html = ""
        var i = 0

        // 块级状态
        var inCodeFence = false
        var codeBuffer: [String] = []
        var listStack: [String] = []   // "ul" / "ol"
        var paragraphBuffer: [String] = []
        var tableBuffer: [String] = []

        func flushParagraph() {
            guard !paragraphBuffer.isEmpty else { return }
            let joined = paragraphBuffer.joined(separator: "<br>")
            html += "<p>\(joined)</p>\n"
            paragraphBuffer.removeAll()
        }
        func closeLists() {
            while let last = listStack.popLast() { html += "</\(last)>\n" }
        }
        func flushTable() {
            guard !tableBuffer.isEmpty else { return }
            html += renderTable(tableBuffer)
            tableBuffer.removeAll()
        }
        func flushBlocks() {
            flushParagraph()
            flushTable()
            closeLists()
        }

        while i < lines.count {
            let rawLine = lines[i]
            let line = rawLine.trimmingCharacters(in: .whitespaces)

            // 代码围栏
            if line.hasPrefix("```") {
                if inCodeFence {
                    html += "<pre><code>" + codeBuffer.map { escape($0) }.joined(separator: "\n") + "</code></pre>\n"
                    codeBuffer.removeAll()
                    inCodeFence = false
                } else {
                    flushBlocks()
                    inCodeFence = true
                }
                i += 1; continue
            }
            if inCodeFence { codeBuffer.append(rawLine); i += 1; continue }

            // 表格行(以 | 开头且含 |)
            if line.hasPrefix("|") && line.contains("|") {
                flushParagraph(); closeLists()
                tableBuffer.append(line)
                i += 1; continue
            } else if !tableBuffer.isEmpty {
                flushTable()
            }

            // 空行 → 段落 / 列表分隔
            if line.isEmpty {
                flushParagraph(); closeLists()
                i += 1; continue
            }

            // 分隔线
            if line == "---" || line == "***" || line == "___" {
                flushBlocks()
                html += "<hr>\n"
                i += 1; continue
            }

            // 标题
            if let (level, text) = heading(line) {
                flushBlocks()
                html += "<h\(level)>\(inline(text))</h\(level)>\n"
                i += 1; continue
            }

            // 引用
            if line.hasPrefix(">") {
                flushParagraph(); closeLists(); flushTable()
                let content = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
                html += "<blockquote>\(inline(content))</blockquote>\n"
                i += 1; continue
            }

            // 无序列表
            if let item = unorderedItem(line) {
                flushParagraph(); flushTable()
                if listStack.last != "ul" { closeLists(); html += "<ul>\n"; listStack.append("ul") }
                html += "<li>\(inline(item))</li>\n"
                i += 1; continue
            }
            // 有序列表
            if let item = orderedItem(line) {
                flushParagraph(); flushTable()
                if listStack.last != "ol" { closeLists(); html += "<ol>\n"; listStack.append("ol") }
                html += "<li>\(inline(item))</li>\n"
                i += 1; continue
            }

            // 普通段落行
            closeLists()
            paragraphBuffer.append(inline(line))
            i += 1
        }

        if inCodeFence {
            html += "<pre><code>" + codeBuffer.map { escape($0) }.joined(separator: "\n") + "</code></pre>\n"
        }
        flushBlocks()
        return html
    }

    // MARK: - 块级解析

    private static func heading(_ line: String) -> (Int, String)? {
        var level = 0
        var idx = line.startIndex
        while idx < line.endIndex, line[idx] == "#", level < 6 {
            level += 1; idx = line.index(after: idx)
        }
        guard level > 0, idx < line.endIndex, line[idx] == " " else { return nil }
        let text = String(line[line.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
        return (level, text)
    }

    private static func unorderedItem(_ line: String) -> String? {
        for marker in ["- ", "* ", "• "] where line.hasPrefix(marker) {
            return String(line.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    private static func orderedItem(_ line: String) -> String? {
        // 形如 "1. xxx" / "12) xxx"
        var digits = ""
        var idx = line.startIndex
        while idx < line.endIndex, line[idx].isNumber { digits.append(line[idx]); idx = line.index(after: idx) }
        guard !digits.isEmpty, idx < line.endIndex else { return nil }
        let sep = line[idx]
        guard sep == "." || sep == ")" else { return nil }
        let after = line.index(after: idx)
        guard after < line.endIndex, line[after] == " " else { return nil }
        return String(line[line.index(after: after)...]).trimmingCharacters(in: .whitespaces)
    }

    private static func renderTable(_ rows: [String]) -> String {
        // 过滤分隔行(|---|---|)。第一行当表头。
        func cells(_ row: String) -> [String] {
            var s = row
            if s.hasPrefix("|") { s.removeFirst() }
            if s.hasSuffix("|") { s.removeLast() }
            return s.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        func isSeparator(_ row: String) -> Bool {
            let c = cells(row)
            return !c.isEmpty && c.allSatisfy { cell in
                let t = cell.replacingOccurrences(of: " ", with: "")
                return !t.isEmpty && t.allSatisfy { $0 == "-" || $0 == ":" }
            }
        }
        let dataRows = rows.filter { !isSeparator($0) }
        guard let header = dataRows.first else { return "" }
        var out = "<table>\n<thead><tr>"
        for c in cells(header) { out += "<th>\(inline(c))</th>" }
        out += "</tr></thead>\n<tbody>\n"
        for row in dataRows.dropFirst() {
            out += "<tr>"
            for c in cells(row) { out += "<td>\(inline(c))</td>" }
            out += "</tr>\n"
        }
        out += "</tbody>\n</table>\n"
        return out
    }

    // MARK: - 行内解析

    /// 行内:先转义 HTML,再处理代码`、链接[]()（以占位保护防止 URL 里的 `_`/`__`/`*` 被强调破坏）、粗体**、斜体*。
    static func inline(_ text: String) -> String {
        // 1) 行内代码先抠出来占位,避免里面的 * _ []() 被误解析。
        var codePlaceholders: [String] = []
        var working = ""
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            if chars[i] == "`" {
                var j = i + 1
                while j < chars.count, chars[j] != "`" { j += 1 }
                if j < chars.count {
                    let code = String(chars[(i + 1)..<j])
                    let token = "\u{0}CODE\(codePlaceholders.count)\u{0}"
                    codePlaceholders.append("<code>\(escape(code))</code>")
                    working += token
                    i = j + 1
                    continue
                }
            }
            working.append(chars[i]); i += 1
        }

        // 2) 转义其余文本
        var html = escape(working)

        // 3) 链接 [text](url) 抽成占位符保护,防止 href 中的 __ / ** / * 被后续强调规则破坏。
        var linkPlaceholders: [String] = []
        html = extractLinks(html, placeholders: &linkPlaceholders)

        // 4) 粗体 / 斜体
        html = applyEmphasis(html)

        // 5) 先还原链接,再还原行内代码（支持链接文本内含行内代码）。
        for (idx, rep) in linkPlaceholders.enumerated() {
            html = html.replacingOccurrences(of: "\u{0}LINK\(idx)\u{0}", with: rep)
        }
        for (idx, rep) in codePlaceholders.enumerated() {
            html = html.replacingOccurrences(of: "\u{0}CODE\(idx)\u{0}", with: rep)
        }
        return html
    }

    private static func applyEmphasis(_ text: String) -> String {
        var html = text
        html = replacePaired(html, marker: "**", tag: "strong", respectWordBoundary: false)
        html = replacePaired(html, marker: "__", tag: "strong", respectWordBoundary: true)
        html = replacePaired(html, marker: "*", tag: "em", respectWordBoundary: false)
        return html
    }

    private static func replacePaired(
        _ text: String,
        marker: String,
        tag: String,
        respectWordBoundary: Bool
    ) -> String {
        guard text.contains(marker) else { return text }
        if !respectWordBoundary {
            let parts = text.components(separatedBy: marker)
            // 需要奇数段(偶数个分隔)才成对;不成对原样拼回。
            guard parts.count >= 3, parts.count % 2 == 1 else { return text }
            var out = parts[0]
            var idx = 1
            while idx < parts.count {
                out += "<\(tag)>\(parts[idx])</\(tag)>"
                if idx + 1 < parts.count { out += parts[idx + 1] }
                idx += 2
            }
            return out
        }

        // 遵循 CommonMark 词内下划线保护：仅当 `__` 两侧不是字母/数字时视为强调边界，
        // 避免 snake__case__ident 或路径片段里的双下划线被误转为 <strong>。
        let chars = Array(text)
        let markerChars = Array(marker)
        let mLen = markerChars.count
        var out = ""
        var i = 0

        func matchesMarker(at pos: Int) -> Bool {
            guard pos + mLen <= chars.count else { return false }
            for k in 0..<mLen where chars[pos + k] != markerChars[k] { return false }
            return true
        }
        func isWordChar(_ c: Character) -> Bool {
            c.isLetter || c.isNumber
        }

        while i < chars.count {
            if matchesMarker(at: i) {
                let prevIsWord = i > 0 && isWordChar(chars[i - 1])
                if !prevIsWord {
                    // 寻找合法闭合 marker
                    var j = i + mLen
                    var closePos: Int?
                    while j + mLen <= chars.count {
                        if matchesMarker(at: j) {
                            let nextIsWord = (j + mLen < chars.count) && isWordChar(chars[j + mLen])
                            if !nextIsWord && j > i + mLen {
                                closePos = j
                                break
                            }
                        }
                        j += 1
                    }
                    if let end = closePos {
                        let inner = String(chars[(i + mLen)..<end])
                        out += "<\(tag)>\(inner)</\(tag)>"
                        i = end + mLen
                        continue
                    }
                }
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    private static func extractLinks(_ text: String, placeholders: inout [String]) -> String {
        // 已转义文本里查找 [label](url)，把生成的 <a> 存入占位符保护 href。
        guard text.contains("](") else { return text }
        var result = ""
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            if chars[i] == "[" {
                if let close = indexOf(chars, "]", from: i + 1),
                   close + 1 < chars.count, chars[close + 1] == "(",
                   let paren = indexOf(chars, ")", from: close + 2) {
                    let rawLabel = String(chars[(i + 1)..<close])
                    let url = String(chars[(close + 2)..<paren]).trimmingCharacters(in: .whitespaces)
                    if isSafeURL(url) {
                        let formattedLabel = applyEmphasis(rawLabel)
                        let token = "\u{0}LINK\(placeholders.count)\u{0}"
                        placeholders.append("<a href=\"\(url)\" target=\"_blank\" rel=\"noopener noreferrer\">\(formattedLabel)</a>")
                        result += token
                        i = paren + 1
                        continue
                    }
                }
            }
            result.append(chars[i]); i += 1
        }
        return result
    }

    private static func indexOf(_ chars: [Character], _ target: Character, from: Int) -> Int? {
        var i = from
        while i < chars.count { if chars[i] == target { return i }; i += 1 }
        return nil
    }

    private static func isSafeURL(_ url: String) -> Bool {
        guard !url.isEmpty else { return false }
        // 禁止包含空白、控制字符或引号，防止属性逃逸。
        for scalar in url.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7F || CharacterSet.whitespacesAndNewlines.contains(scalar) {
                return false
            }
            if scalar == "\"" || scalar == "'" || scalar == "<" || scalar == ">" {
                return false
            }
        }
        let lower = url.lowercased()
        return lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("mailto:") || lower.hasPrefix("#")
    }

    /// HTML 转义。注意:链接 url 是 escape 之后再拼 href 的,故 & 已转 &amp; 不会破坏属性。
    static func escape(_ text: String) -> String {
        var s = text
        s = s.replacingOccurrences(of: "&", with: "&amp;")
        s = s.replacingOccurrences(of: "<", with: "&lt;")
        s = s.replacingOccurrences(of: ">", with: "&gt;")
        s = s.replacingOccurrences(of: "\"", with: "&quot;")
        s = s.replacingOccurrences(of: "'", with: "&#39;")
        return s
    }

    /// HTML 属性值专用转义：折叠换行与控制字符并完整转义 5 个 HTML 危险字符。
    static func escapeAttribute(_ text: String) -> String {
        let singleLine = text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\u{0}", with: "")
        return escape(singleLine)
    }

    /// 供嵌入 `<script>` 标签内的 JSON/字符串安全转义，彻底杜绝 `</script>` / `<!--` 闭合注入与行分隔符逃逸。
    static func escapeForInlineScript(_ text: String) -> String {
        var s = text
        s = s.replacingOccurrences(of: "<", with: "\\u003c")
        s = s.replacingOccurrences(of: ">", with: "\\u003e")
        s = s.replacingOccurrences(of: "&", with: "\\u0026")
        s = s.replacingOccurrences(of: "\u{2028}", with: "\\u2028")
        s = s.replacingOccurrences(of: "\u{2029}", with: "\\u2029")
        return s
    }

    /// 对内联 `<script>` 源码做闭合标签防御清洗，防止任意大小写 `</script` 或 `<!--` 提前闭合脚本块。
    static func safeInlineScript(_ script: String) -> String {
        var out = script
        if let regex = try? NSRegularExpression(pattern: #"</\s*script"#, options: [.caseInsensitive]) {
            let range = NSRange(location: 0, length: (out as NSString).length)
            out = regex.stringByReplacingMatches(in: out, options: [], range: range, withTemplate: "<\\\\/script")
        }
        out = out.replacingOccurrences(of: "<!--", with: "<\\!--")
        return out
    }
}
