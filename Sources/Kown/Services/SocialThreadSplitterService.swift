import Foundation

/// 跨平台串推语义无损拆楼、首推 Hook 吸引力评分与文案优化引擎。
///
/// 核心能力：
/// 1. 语义无损拆楼：按段落、句末标点与 Markdown 代码块智能断楼，严禁劈裂完整句子与 URL；
/// 2. 首推黄金钩子 0–100 多维评分（悬念感 / 数字对比 / 反常识冲突 / 节奏简洁度）；
/// 3. 一键生成 3 套差异化备选开篇 Hook 与尾楼 TL;DR 互动引导；
/// 4. 单楼超字数一键拆分与本地智能瘦身。
enum SocialThreadSplitterService {

    // MARK: - 语义无损拆楼

    /// 将长文本按目标平台规格与编号样式语义无损拆分为多楼 `SocialThreadDraft`。
    static func split(
        text: String,
        title: String = "Kown 串推草稿",
        topic: String? = nil,
        platform: SocialThreadPlatform = .x,
        numberingStyle: SocialThreadNumberingStyle? = nil,
        includeClosingCTA: Bool = false,
        authorName: String = "Kown 智囊团",
        authorHandle: String = "@kown_ai"
    ) -> SocialThreadDraft {
        let effectiveNumbering = numberingStyle ?? platform.recommendedNumberingStyle
        let normalized = normalizeLineEndings(text)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !normalized.isEmpty else {
            return SocialThreadDraft(
                title: title,
                authorName: authorName,
                authorHandle: authorHandle,
                platform: platform,
                numberingStyle: effectiveNumbering,
                posts: [],
                hookAnalysis: evaluateHook(""),
                hookCandidates: generateHookCandidates(
                    from: "",
                    topic: topic ?? title,
                    platform: platform,
                    numberingStyle: effectiveNumbering
                )
            )
        }

        let blocks = parseSemanticBlocks(normalized)

        // 迭代收敛楼层总数对应的后缀权重预算（防止 9→10 楼跨位数导致末楼超限）
        var estimatedTotal = max(1, estimateInitialPostCount(for: normalized, platform: platform) + (includeClosingCTA ? 1 : 0))
        var packedBodies: [String] = []

        for _ in 0..<4 {
            let suffixBudget = maxSuffixBudget(
                estimatedTotal: estimatedTotal,
                platform: platform,
                numbering: effectiveNumbering
            )
            let bodyBudget = max(24, platform.maxCharacterLimit - suffixBudget)
            let candidateBodies = packBlocks(blocks, bodyBudget: bodyBudget, platform: platform)
            let projectedTotal = candidateBodies.count + (includeClosingCTA ? 1 : 0)

            let allFit = candidateBodies.enumerated().allSatisfy { idx, body in
                !SocialThreadCharacterMeter.measure(
                    body: body,
                    platform: platform,
                    index: idx + 1,
                    total: max(1, projectedTotal),
                    numbering: effectiveNumbering
                ).isOverLimit
            }

            packedBodies = candidateBodies
            if allFit && projectedTotal <= estimatedTotal {
                break
            }
            estimatedTotal = max(projectedTotal, estimatedTotal + 1)
        }

        var posts: [SocialThreadPost] = packedBodies.enumerated().map { idx, body in
            SocialThreadPost(
                role: idx == 0 ? .hook : .body,
                body: body
            )
        }

        if includeClosingCTA && !posts.isEmpty {
            let closingIndex = posts.count + 1
            let closing = buildClosingCTA(
                from: normalized,
                topic: topic ?? title,
                platform: platform,
                numberingStyle: effectiveNumbering,
                index: closingIndex,
                total: closingIndex
            )
            posts.append(closing)
        }

        let firstBody = posts.first?.body ?? ""
        let hookAnalysis = evaluateHook(firstBody)
        let hookCandidates = generateHookCandidates(
            from: normalized,
            topic: topic ?? extractCoreTopic(from: normalized, fallback: title),
            platform: platform,
            numberingStyle: effectiveNumbering,
            estimatedThreadCount: max(3, posts.count)
        )

        return SocialThreadDraft(
            title: title,
            authorName: authorName,
            authorHandle: authorHandle,
            platform: platform,
            numberingStyle: effectiveNumbering,
            posts: posts,
            hookAnalysis: hookAnalysis,
            hookCandidates: hookCandidates
        )
    }

    /// 将单个超字数楼层一键语义拆分为 2+ 个均符合平台上限的楼层。
    static func splitOverLimitPost(
        _ post: SocialThreadPost,
        platform: SocialThreadPlatform,
        numberingStyle: SocialThreadNumberingStyle,
        index: Int,
        total: Int
    ) -> [SocialThreadPost] {
        let projectedTotal = max(total + 1, index + 1)
        let suffixBudget = maxSuffixBudget(
            estimatedTotal: projectedTotal,
            platform: platform,
            numbering: numberingStyle
        )
        let bodyBudget = max(24, platform.maxCharacterLimit - suffixBudget)
        let blocks = parseSemanticBlocks(normalizeLineEndings(post.body))
        let pieces = packBlocks(blocks, bodyBudget: bodyBudget, platform: platform)

        guard pieces.count > 1 else {
            // 若本身已是单段但稍超限，按句/子句强行一分为二
            let forced = forceBisectText(post.body, bodyBudget: bodyBudget, platform: platform)
            return forced.enumerated().map { offset, piece in
                SocialThreadPost(
                    role: offset == 0 ? post.role : .body,
                    speakerLabel: offset == 0 ? post.speakerLabel : post.speakerLabel.map { "\($0)（续）" },
                    body: piece
                )
            }
        }

        return pieces.enumerated().map { offset, piece in
            SocialThreadPost(
                role: offset == 0 ? post.role : .body,
                speakerLabel: offset == 0 ? post.speakerLabel : post.speakerLabel.map { "\($0)（续）" },
                body: piece
            )
        }
    }

    /// 本地一键瘦身：去除冗余填充词与 Markdown 噪音并在完整句/子句边界优雅收口，确保不超过平台上限且不劈裂 URL。
    static func condensePostLocally(
        _ post: SocialThreadPost,
        platform: SocialThreadPlatform,
        numberingStyle: SocialThreadNumberingStyle,
        index: Int,
        total: Int
    ) -> SocialThreadPost {
        let current = post.meter(
            platform: platform,
            index: index,
            total: total,
            numbering: numberingStyle
        )
        guard current.isOverLimit else { return post }

        let suffixBudget = numberingStyle.reservedWeight(index: index, total: total, platform: platform)
        let bodyBudget = max(16, platform.maxCharacterLimit - suffixBudget)

        var text = stripRedundantFillers(post.body)
        if measureWeight(text, platform: platform) <= bodyBudget {
            var updated = post
            updated.body = text
            return updated
        }

        // 优先在完整句子边界截取
        let sentences = splitIntoSentences(text)
        if sentences.count > 1 {
            var acc = ""
            for sentence in sentences {
                let candidate = acc.isEmpty ? sentence : (acc + sentence)
                if measureWeight(candidate, platform: platform) <= bodyBudget {
                    acc = candidate
                } else {
                    break
                }
            }
            if !acc.isEmpty && measureWeight(acc, platform: platform) >= bodyBudget / 2 {
                var updated = post
                updated.body = acc.trimmingCharacters(in: .whitespacesAndNewlines)
                return updated
            }
        }

        // 次优：按 URL 保护的词元边界截断并补 `…`
        text = truncatePreservingURLs(text, maxWeight: bodyBudget, platform: platform, ellipsis: "…")
        var updated = post
        updated.body = text
        return updated
    }

    // MARK: - 首推黄金钩子 0–100 评分器

    /// 对首推文案执行 0–100 吸引力多维评分：悬念感（35）+ 数字对比（30）+ 反常识冲突（25）+ 节奏简洁度（10）。
    static func evaluateHook(_ text: String) -> SocialThreadHookAnalysis {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return SocialThreadHookAnalysis(
                score: 0,
                suspenseScore: 0,
                numericContrastScore: 0,
                counterIntuitiveScore: 0,
                punchinessScore: 0,
                highlights: [],
                suggestions: ["先写一句直击痛点或抛分歧结论的开篇 Hook。"]
            )
        }

        let lower = trimmed.lowercased()
        var highlights: [String] = []
        var suggestions: [String] = []

        // 1. 悬念感（0...35）
        var suspense = 0
        let suspenseKeywords = [
            "结果", "竟然", "没想到", "直到", "真相", "秘密", "揭秘", "拆解",
            "吵起来", "翻车", "到底", "为什么", "为何", "往下看", "先说结论",
            "实测", "惊呆", "答案", "关键在于", "很多人不知道", "thread",
            "secret", "surprising", "why", "here's why", "turns out", "wait until"
        ]
        let suspenseHits = suspenseKeywords.filter { lower.contains($0) }.count
        suspense += min(22, suspenseHits * 9)
        if trimmed.contains("？") || trimmed.contains("?") {
            suspense += 8
        }
        if trimmed.contains("👇") || trimmed.contains("🧵") || trimmed.contains("↓") || trimmed.contains("…") {
            suspense += 8
        }
        suspense = min(35, suspense)
        if suspense >= 18 {
            highlights.append("悬念留白强")
        } else {
            suggestions.append("加入设问、结果反差或「👇」引导读者点开看下文")
        }

        // 2. 数字对比（0...30）
        var numeric = 0
        let digitMatches = countRegexMatches(#"\d+(?:\.\d+)?%?"#, in: trimmed)
        let chineseNumberMatches = countRegexMatches(#"[一二三四五六七八九十两百千万]+[个条步派倍成项招]"#, in: trimmed)
        let totalNumberSignals = digitMatches + chineseNumberMatches
        if totalNumberSignals >= 2 {
            numeric += 18
        } else if totalNumberSignals == 1 {
            numeric += 12
        }

        let contrastKeywords = [
            "vs", "对比", "比", "倍", "%", "分成", "两派", "阵营", "差距",
            "胜出", "淘汰", "从", "→", "一边", "另一边", "相比", "versus"
        ]
        let contrastHits = contrastKeywords.filter { lower.contains($0) }.count
        if contrastHits > 0 {
            numeric += min(12, contrastHits * 6)
        }
        numeric = min(30, numeric)
        if numeric >= 16 {
            highlights.append("含数字与对比张力")
        } else {
            suggestions.append("补充具体数字或对比（如「4 个 AI」「3 派观点」「效率差 3 倍」）")
        }

        // 3. 反常识 / 冲突张力（0...25）
        var counter = 0
        let contrarianKeywords = [
            "反常识", "其实", "错了", "误区", "别再", "不要再", "居然", "相反",
            "颠覆", "分歧", "打脸", "吵", "争议", "不是", "而是", "很多人以为",
            "大多数人", "你以为", "真相是", "myth", "wrong", "actually", "unpopular", "contrary"
        ]
        let contrarianHits = contrarianKeywords.filter { lower.contains($0) }.count
        counter += min(21, contrarianHits * 7)
        if trimmed.contains("！") || trimmed.contains("!") {
            counter += 4
        }
        counter = min(25, counter)
        if counter >= 14 {
            highlights.append("具反常识/冲突观点")
        } else {
            suggestions.append("提炼一个反直觉结论或直面争议点，制造情绪钩子")
        }

        // 4. 节奏简洁度（0...10）
        let xWeight = SocialThreadCharacterMeter.measureBody(trimmed, platform: .x).weightedLength
        var punchiness = 0
        if (28...220).contains(xWeight) {
            punchiness = 8
        } else if (16...260).contains(xWeight) {
            punchiness = 5
        } else {
            punchiness = 2
            suggestions.append("首推控制在 40~110 个汉字（X 80~220 权重）最易一眼扫完")
        }
        if trimmed.contains("\n") || trimmed.count <= 95 {
            punchiness = min(10, punchiness + 2)
        }
        if punchiness >= 8 {
            highlights.append("开篇节奏利落")
        }

        let totalScore = min(100, suspense + numeric + counter + punchiness)
        return SocialThreadHookAnalysis(
            score: totalScore,
            suspenseScore: suspense,
            numericContrastScore: numeric,
            counterIntuitiveScore: counter,
            punchinessScore: punchiness,
            highlights: highlights,
            suggestions: suggestions
        )
    }

    // MARK: - 3 套备选开篇 Hook 与尾楼 TL;DR 互动引导

    /// 一键生成 3 套差异化备选开篇 Hook（悬念留白 / 数字对比 / 反常识暴击），均确保符合目标平台字数上限。
    static func generateHookCandidates(
        from sourceText: String,
        topic: String? = nil,
        platform: SocialThreadPlatform = .x,
        numberingStyle: SocialThreadNumberingStyle? = nil,
        estimatedThreadCount: Int = 5
    ) -> [SocialThreadHookCandidate] {
        let effectiveNumbering = numberingStyle ?? platform.recommendedNumberingStyle
        let suffixBudget = effectiveNumbering.reservedWeight(
            index: 1,
            total: max(2, estimatedThreadCount),
            platform: platform
        )
        let bodyBudget = max(40, platform.maxCharacterLimit - suffixBudget)
        let coreTopic = extractCoreTopic(from: sourceText, fallback: topic ?? "这个关键问题")
        let shortTopic = truncatePreservingURLs(coreTopic, maxWeight: min(72, bodyBudget / 2), platform: platform, ellipsis: "")
        let countLabel = max(3, min(9, estimatedThreadCount))

        let rawTemplates: [(SocialThreadHookCandidate.Style, String)] = [
            (
                .suspense,
                "关于「\(shortTopic)」，我拆解完才发现真正的答案根本不在表面👇\n\n为什么很多人越努力越跑偏？下面 \(countLabel) 条核心结论直接摊牌："
            ),
            (
                .numericContrast,
                "实测对比了 \(countLabel) 组核心结论：关于「\(shortTopic)」，90% 的人都卡在第 1 步，而真正拉出 3 倍差距的其实是这几点👇"
            ),
            (
                .counterIntuitive,
                "反常识暴击：关于「\(shortTopic)」，90% 的人以为对的做法其实正好相反！\n\n别再踩坑了，\(countLabel) 条清单拆透底层真相👇"
            )
        ]

        return rawTemplates.map { style, raw in
            let fitted = fitWithinBudget(raw, bodyBudget: bodyBudget, platform: platform)
            return SocialThreadHookCandidate(
                style: style,
                text: fitted,
                analysis: evaluateHook(fitted)
            )
        }
    }

    /// 自动生成尾楼 TL;DR 总结与互动引导（支持 X / Threads / 微博 / 即刻）。
    static func buildClosingCTA(
        from sourceText: String,
        topic: String? = nil,
        platform: SocialThreadPlatform = .x,
        numberingStyle: SocialThreadNumberingStyle? = nil,
        index: Int = 5,
        total: Int = 5
    ) -> SocialThreadPost {
        let effectiveNumbering = numberingStyle ?? platform.recommendedNumberingStyle
        let suffixBudget = effectiveNumbering.reservedWeight(index: index, total: total, platform: platform)
        let bodyBudget = max(40, platform.maxCharacterLimit - suffixBudget)

        let takeaway = extractClosingTakeaway(from: sourceText, fallback: topic ?? "抓住最核心的 1 条立刻行动")
        let ctaTail: String
        switch platform {
        case .x, .threads:
            ctaTail = "\n\n你最认同哪一条？评论区聊聊 👇 觉得有启发欢迎转评收藏。"
        case .weibo:
            ctaTail = "\n\n你怎么看？评论区投票聊聊👇 顺手转存不迷路。"
        case .jike:
            ctaTail = "\n\n即友们怎么看？评论区分享你的实操经验👇"
        }

        let tailWeight = measureWeight(ctaTail, platform: platform)
        let prefix = "TL;DR 总结："
        let prefixWeight = measureWeight(prefix, platform: platform)
        let takeawayBudget = max(20, bodyBudget - tailWeight - prefixWeight)
        let fittedTakeaway = truncatePreservingURLs(takeaway, maxWeight: takeawayBudget, platform: platform, ellipsis: "…")
        let full = fitWithinBudget(prefix + fittedTakeaway + ctaTail, bodyBudget: bodyBudget, platform: platform)

        return SocialThreadPost(
            role: .closingCTA,
            speakerLabel: "TL;DR",
            body: full
        )
    }

    // MARK: - 内部语义分块与装箱算法

    enum SemanticBlock: Sendable {
        case codeFence(language: String, contentLines: [String])
        case paragraph(String)
    }

    static func normalizeLineEndings(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    /// 解析 Markdown 语义块：识别并保护围栏代码块（```` ```...``` ````），普通文本按空行分段落。
    static func parseSemanticBlocks(_ text: String) -> [SemanticBlock] {
        let lines = text.components(separatedBy: "\n")
        var blocks: [SemanticBlock] = []
        var paragraphLines: [String] = []
        var inCodeFence = false
        var fenceLanguage = ""
        var codeLines: [String] = []

        func flushParagraph() {
            let rawJoined = paragraphLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            paragraphLines.removeAll()
            guard !rawJoined.isEmpty else { return }
            let cleaned = SocialTextSanitizer.cleanMultilineForSocial(rawJoined, preserveURLs: true)
            if !cleaned.isEmpty {
                blocks.append(.paragraph(cleaned))
            }
        }

        for line in lines {
            let trimmedLine = line.trimmingCharacters(in: .whitespaces)
            if trimmedLine.hasPrefix("```") {
                if !inCodeFence {
                    flushParagraph()
                    inCodeFence = true
                    fenceLanguage = String(trimmedLine.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    codeLines = []
                } else {
                    blocks.append(.codeFence(language: fenceLanguage, contentLines: codeLines))
                    inCodeFence = false
                    fenceLanguage = ""
                    codeLines = []
                }
                continue
            }

            if inCodeFence {
                codeLines.append(line)
            } else if trimmedLine.isEmpty {
                flushParagraph()
            } else {
                paragraphLines.append(line)
            }
        }

        if inCodeFence {
            // 未闭合代码块也保持完整
            blocks.append(.codeFence(language: fenceLanguage, contentLines: codeLines))
        } else {
            flushParagraph()
        }
        return blocks
    }

    /// 将语义块贪心装箱为多个不超过 `bodyBudget` 的楼层正文。
    static func packBlocks(
        _ blocks: [SemanticBlock],
        bodyBudget: Int,
        platform: SocialThreadPlatform
    ) -> [String] {
        var posts: [String] = []
        var current = ""

        func flushCurrent() {
            let cleaned = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty {
                posts.append(cleaned)
            }
            current = ""
        }

        func appendUnit(_ unit: String, separator: String) {
            let trimmed = unit.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }

            if current.isEmpty {
                if measureWeight(trimmed, platform: platform) <= bodyBudget {
                    current = trimmed
                } else {
                    posts.append(trimmed)
                }
                return
            }

            let candidate = current + separator + trimmed
            if measureWeight(candidate, platform: platform) <= bodyBudget {
                current = candidate
            } else {
                flushCurrent()
                current = trimmed
            }
        }

        for block in blocks {
            switch block {
            case .codeFence(let language, let contentLines):
                let fullCode = formatCodeFence(language: language, lines: contentLines)
                if measureWeight(fullCode, platform: platform) <= bodyBudget {
                    appendUnit(fullCode, separator: "\n\n")
                } else {
                    flushCurrent()
                    let chunks = splitOversizedCodeFence(
                        language: language,
                        lines: contentLines,
                        bodyBudget: bodyBudget,
                        platform: platform
                    )
                    posts.append(contentsOf: chunks)
                }

            case .paragraph(let para):
                if measureWeight(para, platform: platform) <= bodyBudget {
                    appendUnit(para, separator: "\n\n")
                    continue
                }

                // 段落超过单楼预算：先结清当前楼层（若当前已较满）再按完整句子装入
                let sentences = splitIntoSentences(para)
                for sentence in sentences {
                    let s = sentence.trimmingCharacters(in: .whitespaces)
                    guard !s.isEmpty else { continue }
                    if measureWeight(s, platform: platform) <= bodyBudget {
                        let sep = current.isEmpty ? "" : (current.hasSuffix("\n") ? "" : " ")
                        // 中英文标点结尾不强加空格
                        let smartSep: String
                        if current.isEmpty {
                            smartSep = ""
                        } else if endsWithCJKPunctuation(current) {
                            smartSep = ""
                        } else {
                            smartSep = sep
                        }
                        let candidate = current + smartSep + s
                        if measureWeight(candidate, platform: platform) <= bodyBudget {
                            current = candidate
                        } else {
                            flushCurrent()
                            current = s
                        }
                    } else {
                        // 单个超长句：在子句/词边界拆分，严格不劈裂 URL
                        flushCurrent()
                        let subPieces = splitOversizedSentence(s, bodyBudget: bodyBudget, platform: platform)
                        for (idx, piece) in subPieces.enumerated() {
                            if idx < subPieces.count - 1 {
                                posts.append(piece)
                            } else {
                                current = piece
                            }
                        }
                    }
                }
            }
        }

        flushCurrent()
        return posts
    }

    /// 语义句子切分：保护 URL、小数点与常见英文缩写，绝不在链接或数字中间断句。
    static func splitIntoSentences(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        let urlRanges = SocialThreadCharacterMeter.detectURLRanges(in: text)

        func isInsideURL(_ idx: String.Index) -> Bool {
            urlRanges.contains { $0.contains(idx) }
        }

        var sentences: [String] = []
        var start = text.startIndex
        var cursor = text.startIndex

        while cursor < text.endIndex {
            let ch = text[cursor]
            let next = text.index(after: cursor)
            var isBoundary = false

            if !isInsideURL(cursor) {
                if ch == "\n" {
                    isBoundary = true
                } else if ch == "。" || ch == "！" || ch == "？" || ch == "；" {
                    isBoundary = true
                } else if ch == "." || ch == "!" || ch == "?" {
                    let isDecimal: Bool = {
                        guard ch == ".", cursor > text.startIndex, next < text.endIndex else { return false }
                        return text[text.index(before: cursor)].isNumber && text[next].isNumber
                    }()
                    let isAbbreviation: Bool = {
                        guard ch == "." else { return false }
                        let prefix = String(text[start..<cursor]).lowercased()
                        let abbrevs = ["e.g", "i.e", "dr", "mr", "ms", "mrs", "vs", "no", "etc", "v"]
                        return abbrevs.contains { prefix.hasSuffix($0) }
                    }()
                    let followedBySpaceOrEnd = (next == text.endIndex)
                        || text[next].isWhitespace
                        || text[next] == "\"" || text[next] == "”" || text[next] == ")"
                    if !isDecimal && !isAbbreviation && followedBySpaceOrEnd {
                        isBoundary = true
                    }
                }
            }

            if isBoundary {
                var end = next
                // 将紧跟的闭合引号/括号保留在本句末尾
                while end < text.endIndex, ["”", "」", "』", "’", "\"", ")", "）"].contains(text[end]) {
                    end = text.index(after: end)
                }
                let piece = String(text[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !piece.isEmpty {
                    sentences.append(piece)
                }
                start = end
                cursor = end
            } else {
                cursor = next
            }
        }

        if start < text.endIndex {
            let tail = String(text[start..<text.endIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !tail.isEmpty {
                sentences.append(tail)
            }
        }
        return sentences
    }

    /// 单个超长句拆分：优先按子句标点，再按受 URL 保护的词元边界切分，严禁切碎 URL。
    private static func splitOversizedSentence(
        _ sentence: String,
        bodyBudget: Int,
        platform: SocialThreadPlatform
    ) -> [String] {
        let tokens = tokenizePreservingURLs(sentence)
        var chunks: [String] = []
        var current = ""

        for token in tokens {
            let candidate = current.isEmpty ? token : (current + token)
            if measureWeight(candidate, platform: platform) <= bodyBudget {
                current = candidate
            } else {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    chunks.append(trimmed)
                }
                let cleanedToken = token.trimmingCharacters(in: .whitespaces)
                if measureWeight(cleanedToken, platform: platform) <= bodyBudget {
                    current = cleanedToken
                } else if !SocialThreadCharacterMeter.detectURLRanges(in: cleanedToken).isEmpty {
                    // URL 作为原子不可劈裂，单独成楼
                    chunks.append(cleanedToken)
                    current = ""
                } else {
                    // 非 URL 超长词元按字符权重安全切片
                    let sliced = sliceRawToken(cleanedToken, maxWeight: bodyBudget, platform: platform)
                    if sliced.count > 1 {
                        chunks.append(contentsOf: sliced.dropLast())
                        current = sliced.last ?? ""
                    } else {
                        current = cleanedToken
                    }
                }
            }
        }

        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty {
            chunks.append(tail)
        }
        return chunks
    }

    /// 按「URL 原子 + 标点子句/空白词元」切分，确保任何 URL 永远是一个不可拆分的整体。
    static func tokenizePreservingURLs(_ text: String) -> [String] {
        let urlRanges = SocialThreadCharacterMeter.detectURLRanges(in: text)
        var tokens: [String] = []

        func appendNonURL(_ slice: Substring) {
            var buf = ""
            for ch in slice {
                buf.append(ch)
                if ch == "，" || ch == "、" || ch == "：" || ch == "," || ch == ";" || ch == " " {
                    tokens.append(buf)
                    buf = ""
                }
            }
            if !buf.isEmpty {
                tokens.append(buf)
            }
        }

        var cursor = text.startIndex
        for range in urlRanges {
            if cursor < range.lowerBound {
                appendNonURL(text[cursor..<range.lowerBound])
            }
            tokens.append(String(text[range]))
            cursor = range.upperBound
        }
        if cursor < text.endIndex {
            appendNonURL(text[cursor..<text.endIndex])
        }
        return tokens
    }

    private static func formatCodeFence(language: String, lines: [String]) -> String {
        let header = "```\(language)"
        let body = lines.joined(separator: "\n")
        return body.isEmpty ? "\(header)\n```" : "\(header)\n\(body)\n```"
    }

    /// 若单个围栏代码块超过单楼预算，按行拆分并在每片自动补齐合法的 ```` ``` ```` 围栏。
    private static func splitOversizedCodeFence(
        language: String,
        lines: [String],
        bodyBudget: Int,
        platform: SocialThreadPlatform
    ) -> [String] {
        let fenceOverhead = measureWeight("```\(language)\n\n```", platform: platform)
        let innerBudget = max(16, bodyBudget - fenceOverhead)
        var chunks: [String] = []
        var currentLines: [String] = []

        for line in lines {
            let candidateLines = currentLines + [line]
            let candidateText = candidateLines.joined(separator: "\n")
            if measureWeight(candidateText, platform: platform) <= innerBudget {
                currentLines = candidateLines
            } else {
                if !currentLines.isEmpty {
                    chunks.append(formatCodeFence(language: language, lines: currentLines))
                    currentLines = []
                }
                if measureWeight(line, platform: platform) <= innerBudget {
                    currentLines = [line]
                } else {
                    let sliced = sliceRawToken(line, maxWeight: innerBudget, platform: platform)
                    for piece in sliced {
                        chunks.append(formatCodeFence(language: language, lines: [piece]))
                    }
                }
            }
        }

        if !currentLines.isEmpty {
            chunks.append(formatCodeFence(language: language, lines: currentLines))
        }
        return chunks
    }

    private static func forceBisectText(
        _ text: String,
        bodyBudget: Int,
        platform: SocialThreadPlatform
    ) -> [String] {
        let sentences = splitIntoSentences(text)
        if sentences.count >= 2 {
            let mid = sentences.count / 2
            let first = sentences[..<mid].joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            let second = sentences[mid...].joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            return [first, second].filter { !$0.isEmpty }
        }
        return splitOversizedSentence(text, bodyBudget: max(20, bodyBudget / 2), platform: platform)
    }

    private static func sliceRawToken(
        _ token: String,
        maxWeight: Int,
        platform: SocialThreadPlatform
    ) -> [String] {
        var pieces: [String] = []
        var buf = ""
        for ch in token {
            let next = buf + String(ch)
            if measureWeight(next, platform: platform) <= maxWeight || buf.isEmpty {
                buf = next
            } else {
                pieces.append(buf)
                buf = String(ch)
            }
        }
        if !buf.isEmpty {
            pieces.append(buf)
        }
        return pieces
    }

    // MARK: - 文本提炼与预算辅助

    static func measureWeight(_ text: String, platform: SocialThreadPlatform) -> Int {
        SocialThreadCharacterMeter.measureBody(text, platform: platform).weightedLength
    }

    static func maxSuffixBudget(
        estimatedTotal: Int,
        platform: SocialThreadPlatform,
        numbering: SocialThreadNumberingStyle
    ) -> Int {
        let safeTotal = max(1, estimatedTotal)
        let first = numbering.reservedWeight(index: 1, total: safeTotal, platform: platform)
        let last = numbering.reservedWeight(index: safeTotal, total: safeTotal, platform: platform)
        return max(first, last)
    }

    static func fitWithinBudget(
        _ text: String,
        bodyBudget: Int,
        platform: SocialThreadPlatform
    ) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if measureWeight(trimmed, platform: platform) <= bodyBudget {
            return trimmed
        }
        return truncatePreservingURLs(trimmed, maxWeight: bodyBudget, platform: platform, ellipsis: "…")
    }

    static func truncatePreservingURLs(
        _ text: String,
        maxWeight: Int,
        platform: SocialThreadPlatform,
        ellipsis: String
    ) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard measureWeight(trimmed, platform: platform) > maxWeight else { return trimmed }

        let ellipsisWeight = measureWeight(ellipsis, platform: platform)
        let allowed = max(4, maxWeight - ellipsisWeight)
        let tokens = tokenizePreservingURLs(trimmed)
        var acc = ""

        for token in tokens {
            let candidate = acc + token
            if measureWeight(candidate, platform: platform) <= allowed {
                acc = candidate
            } else {
                // 若当前还是空的且不是 URL，按字符截取
                if acc.isEmpty && SocialThreadCharacterMeter.detectURLRanges(in: token).isEmpty {
                    acc = sliceRawToken(token, maxWeight: allowed, platform: platform).first ?? ""
                }
                break
            }
        }

        let cleaned = acc.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "，、：,;")))
        return cleaned.isEmpty ? ellipsis : (cleaned + ellipsis)
    }

    static func stripRedundantFillers(_ text: String) -> String {
        var result = SocialTextSanitizer.cleanMultilineForSocial(normalizeLineEndings(text), preserveURLs: true)
        let fillers = [
            "值得注意的是，", "值得注意的是,", "需要注意的是，", "需要注意的是,",
            "需要指出的是，", "需要指出的是,", "不可否认的是，", "不可否认的是,",
            "值得一提的是，", "值得一提的是,", "不得不说，", "不得不说,",
            "总而言之，", "综上所述，", "总的来说，", "其实说白了，", "事实上，",
            "简单来说，", "换句话说，", "毫无疑问，",
            "作为人工智能，", "作为一名AI，", "作为大语言模型，",
            "希望以上内容对您有所帮助！", "希望以上内容对您有所帮助。", "希望以上内容对您有所帮助"
        ]
        for filler in fillers {
            result = result.replacingOccurrences(of: filler, with: "")
        }
        // 清理 Markdown 粗体/标题符号，释放字符预算
        result = result.replacingOccurrences(of: "**", with: "")
        result = result.replacingOccurrences(of: "### ", with: "")
        result = result.replacingOccurrences(of: "## ", with: "")
        result = result.replacingOccurrences(of: "# ", with: "")
        while result.contains("\n\n\n") {
            result = result.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        while result.contains("  ") {
            result = result.replacingOccurrences(of: "  ", with: " ")
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func extractCoreTopic(from sourceText: String, fallback: String) -> String {
        let cleaned = stripRedundantFillers(sourceText)
        let firstLine = cleaned
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? ""

        let candidate: String
        if !fallback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && fallback != "Kown 串推草稿" {
            candidate = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if !firstLine.isEmpty {
            candidate = firstLine
        } else {
            candidate = "这个话题"
        }

        let trimmed = candidate.trimmingCharacters(in: CharacterSet(charactersIn: "「」\"\"''《》？?！!。"))
        return String(trimmed.prefix(32))
    }

    private static func extractClosingTakeaway(from sourceText: String, fallback: String) -> String {
        let cleaned = stripRedundantFillers(sourceText)
        let sentences = splitIntoSentences(cleaned)
        if let lastMeaningful = sentences.last(where: { $0.count >= 8 }) {
            return lastMeaningful
        }
        if let firstMeaningful = sentences.first(where: { !$0.isEmpty }) {
            return firstMeaningful
        }
        return fallback
    }

    private static func estimateInitialPostCount(for text: String, platform: SocialThreadPlatform) -> Int {
        let totalWeight = measureWeight(text, platform: platform)
        let safePerPost = max(40, platform.maxCharacterLimit - 12)
        return max(1, (totalWeight + safePerPost - 1) / safePerPost)
    }

    private static func endsWithCJKPunctuation(_ text: String) -> Bool {
        guard let last = text.last else { return false }
        return ["。", "！", "？", "；", "，", "：", "）", "」", "』", "》"].contains(last)
    }

    private static func countRegexMatches(_ pattern: String, in text: String) -> Int {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return 0 }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.numberOfMatches(in: text, options: [], range: range)
    }

    // MARK: - Round 3: 多模型议会 / 对比「4 个 AI 吵起来了」病毒式串推模板

    /// LLM 润色精简模式。
    enum SocialThreadPolishMode: String, CaseIterable, Identifiable, Sendable {
        /// 精简瘦身至平台安全字数内，保留核心论点与 URL。
        case condense
        /// 强化首推 Hook 悬念、数字对比与反常识张力。
        case sharpenHook
        /// 提炼犀利金句与社交媒体口语节奏。
        case punchyVoice

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .condense: return "AI 一键瘦身"
            case .sharpenHook: return "AI 强化 Hook"
            case .punchyVoice: return "AI 犀利润色"
            }
        }
    }

    /// 单个 AI 的立场分类（用于识别议会共识 vs 分歧阵营）。
    private enum ModelPolarity: String, Sendable {
        case positive
        case negative
        case conditional

        var shortBadge: String {
            switch self {
            case .positive: return "赞成派"
            case .negative: return "反对派"
            case .conditional: return "审慎派"
            }
        }
    }

    private struct ExtractedModelStance {
        let modelName: String
        let rawResponse: String
        let polarity: ModelPolarity
        let crispTake: String
    }

    /// 将多模型回答（`[模型名: 回答]` + 可选主席结论）一键编排为「4 个 AI 吵起来了」高传播串推结构：
    /// - 1 楼（Hook）：亮明议题与分歧结论（含数字对比 + 悬念引导）；
    /// - 2 ~ (N+1) 楼（AI 观点）：各 AI 核心犀利观点，逐一压缩在目标平台权重预算内；
    /// - 尾楼（TL;DR 互动）：主席裁决/核心结论 + 投票提问 CTA。
    static func buildMultiModelDebateThread(
        prompt: String,
        responses: [String: String],
        chairSummary: String? = nil,
        modelOrder: [String]? = nil,
        platform: SocialThreadPlatform = .x,
        numberingStyle: SocialThreadNumberingStyle? = nil,
        authorName: String = "Kown AI 议会",
        authorHandle: String = "@kown_ai"
    ) -> SocialThreadDraft {
        let effectiveNumbering = numberingStyle ?? platform.recommendedNumberingStyle
        let cleanPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let topic = cleanPrompt.isEmpty ? "这个争议话题" : cleanPrompt

        // 确定模型出场顺序（尊重显式 modelOrder，否则按名称稳定排序，过滤空回答）
        let orderedKeys: [String] = {
            if let explicit = modelOrder, !explicit.isEmpty {
                let explicitFiltered = explicit.filter { key in
                    guard let val = responses[key] else { return false }
                    return !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }
                let remaining = responses.keys
                    .filter { !explicitFiltered.contains($0) }
                    .filter { !(responses[$0]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }
                    .sorted()
                return explicitFiltered + remaining
            }
            return responses.keys
                .filter { !(responses[$0]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }
                .sorted()
        }()

        guard !orderedKeys.isEmpty else {
            return split(
                text: chairSummary ?? topic,
                title: topic,
                topic: topic,
                platform: platform,
                numberingStyle: effectiveNumbering,
                includeClosingCTA: true,
                authorName: authorName,
                authorHandle: authorHandle
            )
        }

        let stances: [ExtractedModelStance] = orderedKeys.map { name in
            let raw = responses[name] ?? ""
            return ExtractedModelStance(
                modelName: name,
                rawResponse: raw,
                polarity: classifyModelPolarity(raw),
                crispTake: extractSharpArgument(from: raw)
            )
        }

        // 总楼层数 = 1（首推 Hook） + N（各 AI 观点） + 1（尾楼主席总结与投票）
        let totalPosts = stances.count + 2
        let suffixBudget = maxSuffixBudget(
            estimatedTotal: totalPosts,
            platform: platform,
            numbering: effectiveNumbering
        )
        let bodyBudget = max(48, platform.maxCharacterLimit - suffixBudget)

        // 统计分歧情况
        let positiveList = stances.filter { $0.polarity == .positive }
        let negativeList = stances.filter { $0.polarity == .negative }
        let conditionalList = stances.filter { $0.polarity == .conditional }
        let distinctCamps = [positiveList.count, negativeList.count, conditionalList.count].filter { $0 > 0 }.count
        let hasDisagreement = distinctCamps >= 2

        let splitSummary = buildCampSplitSummary(
            positive: positiveList,
            negative: negativeList,
            conditional: conditionalList,
            total: stances.count
        )

        // 1 楼：首推亮分歧结论 Hook
        let shortTopic = truncatePreservingURLs(
            topic.trimmingCharacters(in: CharacterSet(charactersIn: "「」\"\"''")),
            maxWeight: min(76, bodyBudget / 2),
            platform: platform,
            ellipsis: "…"
        )
        let rawHook: String
        if hasDisagreement {
            rawHook = "🔥 \(stances.count) 个 AI 吵起来了！关于「\(shortTopic)」，居然直接分成 \(distinctCamps) 派（\(splitSummary)）！\n\n反常识的是每家都言之凿凿，下面逐楼亮出各 AI 最犀利的核心观点👇"
        } else {
            rawHook = "🤯 罕见！把「\(shortTopic)」同时丢给 \(stances.count) 个 AI，结果竟然全票一致（\(splitSummary)）！\n\n但各家给出的底层理由完全不同，逐楼拆给你看👇"
        }
        let hookBody = fitWithinBudget(rawHook, bodyBudget: bodyBudget, platform: platform)

        var posts: [SocialThreadPost] = [
            SocialThreadPost(
                role: .hook,
                speakerLabel: "\(stances.count) AI 议会",
                body: hookBody
            )
        ]

        // 2 ~ (N+1) 楼：各 AI 核心犀利观点
        let slotBadges = ["🤖", "🧠", "💎", "⚡️", "🧭", "🔍"]
        for (idx, stance) in stances.enumerated() {
            let icon = slotBadges[idx % slotBadges.count]
            let header = "\(icon) 【\(stance.modelName) · \(stance.polarity.shortBadge)】\n"
            let headerWeight = measureWeight(header, platform: platform)
            let takeBudget = max(24, bodyBudget - headerWeight)
            let fittedTake = truncatePreservingURLs(
                stance.crispTake,
                maxWeight: takeBudget,
                platform: platform,
                ellipsis: "…"
            )
            let fullBody = fitWithinBudget(header + fittedTake, bodyBudget: bodyBudget, platform: platform)
            posts.append(
                SocialThreadPost(
                    role: .aiStance,
                    speakerLabel: stance.modelName,
                    body: fullBody
                )
            )
        }

        // 尾楼：主席裁决 / 总结 + 互动投票提问
        let closingBody = buildMultiModelClosingPost(
            stances: stances,
            chairSummary: chairSummary,
            hasDisagreement: hasDisagreement,
            bodyBudget: bodyBudget,
            platform: platform
        )
        posts.append(
            SocialThreadPost(
                role: .closingCTA,
                speakerLabel: chairSummary?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? "主席裁决" : "议会总结",
                body: closingBody
            )
        )

        // 生成 3 套多模型议会专属备选 Hook
        let hookCandidates = generateMultiModelHookCandidates(
            shortTopic: shortTopic,
            modelCount: stances.count,
            splitSummary: splitSummary,
            hasDisagreement: hasDisagreement,
            bodyBudget: bodyBudget,
            platform: platform
        )

        return SocialThreadDraft(
            title: "\(stances.count) 个 AI 吵起来了：\(String(topic.prefix(24)))",
            authorName: authorName,
            authorHandle: authorHandle,
            platform: platform,
            numberingStyle: effectiveNumbering,
            posts: posts,
            hookAnalysis: evaluateHook(hookBody),
            hookCandidates: hookCandidates
        )
    }

    /// 直接从 Kown 会话 `Turn`（支持议会 / 对比 / 辩论模式）构建病毒式多模型串推草稿。
    static func buildMultiModelDebateThread(
        from turn: Turn,
        platform: SocialThreadPlatform = .x,
        numberingStyle: SocialThreadNumberingStyle? = nil
    ) -> SocialThreadDraft {
        let rawMap: [String: String] = {
            if !turn.responses.isEmpty {
                return turn.responses
            }
            if let lastDebate = turn.debateRounds?.last, !lastDebate.responses.isEmpty {
                return lastDebate.responses
            }
            return [:]
        }()

        let orderedIDs: [String] = {
            if !turn.panelOrder.isEmpty {
                return turn.panelOrder
            }
            if let lastOrder = turn.debateRounds?.last?.panelOrder, !lastOrder.isEmpty {
                return lastOrder
            }
            return rawMap.keys.sorted()
        }()

        var namedResponses: [String: String] = [:]
        var orderedNames: [String] = []
        var usedNames: Set<String> = []

        for id in orderedIDs {
            guard let text = rawMap[id],
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                continue
            }
            let rawName: String
            if let cfg = turn.providerSnapshot[id] {
                let modelShort = cfg.model.trimmingCharacters(in: .whitespacesAndNewlines)
                rawName = modelShort.isEmpty ? cfg.displayName : "\(cfg.displayName) (\(modelShort))"
            } else {
                rawName = id
            }
            var uniqueName = rawName
            var suffix = 2
            while usedNames.contains(uniqueName) {
                uniqueName = "\(rawName) #\(suffix)"
                suffix += 1
            }
            usedNames.insert(uniqueName)
            namedResponses[uniqueName] = text
            orderedNames.append(uniqueName)
        }

        let chair = [turn.chairSummary, turn.summaryText]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }

        return buildMultiModelDebateThread(
            prompt: turn.prompt,
            responses: namedResponses,
            chairSummary: chair,
            modelOrder: orderedNames,
            platform: platform,
            numberingStyle: numberingStyle
        )
    }

    // MARK: - 流式 LLM 润色与精简

    /// 构造针对目标平台与剩余预算的 LLM 润色提示词（纯函数，便于测试与审计）。
    static func buildPolishPrompt(
        post: SocialThreadPost,
        platform: SocialThreadPlatform,
        numberingStyle: SocialThreadNumberingStyle,
        index: Int,
        total: Int,
        mode: SocialThreadPolishMode
    ) -> (system: String, user: String) {
        let suffixBudget = numberingStyle.reservedWeight(index: index, total: total, platform: platform)
        let targetBudget = max(24, platform.maxCharacterLimit - suffixBudget)
        let countingNote = platform.usesXWeightedCounting
            ? "X 加权规则：每个中文/全角/Emoji 占 2 权重，ASCII 占 1 权重，URL 固定占 23 权重；请将正文严格控制在 \(targetBudget) 权重以内（约 \(targetBudget / 2) 个汉字）。"
            : "\(platform.displayName) 规则：正文严格控制在 \(targetBudget) 字以内。"

        let modeInstruction: String
        switch mode {
        case .condense:
            modeInstruction = "在不丢失核心论点、具体数字和所有 URL 的前提下，极致精简冗余措辞，使单楼自然落入字数限制内。"
        case .sharpenHook:
            modeInstruction = "强化开篇吸引力：加入清晰的数字对比、悬念留白或反常识张力，让读者一眼想点开看完整串推。"
        case .punchyVoice:
            modeInstruction = "改写为干脆利落的社交媒体口语节奏，删除 AI 腔与套话，保留犀利观点与可读性。"
        }

        let system = """
        你是一位精通 X (Twitter)、Threads、微博与即刻传播节奏的社交媒体编辑。
        \(countingNote)
        规则：
        1. 仅输出改写后的单楼正文纯文本，不要输出解释、前缀、引号或 Markdown 代码块；
        2. 不要自行添加 \(index)/\(total) 或 🧵 等楼层编号后缀（系统会自动拼接）；
        3. 原文如包含 URL 链接，必须原样完整保留，绝不可截断或篡改。
        """

        let roleHint = post.speakerLabel.map { "【角色/模型：\($0)】" } ?? "【楼层类型：\(post.role.badgeLabel)】"
        let user = """
        目标平台：\(platform.displayName)（第 \(index)/\(total) 楼）\(roleHint)
        润色任务：\(modeInstruction)

        原文：
        \(post.body)
        """
        return (system, user)
    }

    /// 流式调用 LLM 润色/精简单个楼层，逐片吐出当前累积的洁净文本。
    ///
    /// 默认通过 `ProviderRegistry.client(for: config.kind)` 发起流式请求；测试时可注入自定义 `LLMClient`。
    static func streamPolishPost(
        _ post: SocialThreadPost,
        platform: SocialThreadPlatform,
        numberingStyle: SocialThreadNumberingStyle,
        index: Int,
        total: Int,
        mode: SocialThreadPolishMode = .condense,
        config: ProviderConfig,
        apiKey: String,
        client: (any LLMClient)? = nil
    ) -> AsyncThrowingStream<String, Error> {
        let promptPair = buildPolishPrompt(
            post: post,
            platform: platform,
            numberingStyle: numberingStyle,
            index: index,
            total: total,
            mode: mode
        )
        let activeClient = client ?? ProviderRegistry.client(for: config.kind)
        var options = ChatOptions.default
        options.systemPrompt = promptPair.system
        options.temperature = mode == .condense ? 0.35 : 0.65

        let upstream = activeClient.stream(
            prompt: promptPair.user,
            options: options,
            config: config,
            apiKey: apiKey
        )

        return AsyncThrowingStream { continuation in
            let task = Task {
                var accumulated = ""
                do {
                    for try await chunk in upstream {
                        if case .text(let delta) = chunk, !delta.isEmpty {
                            accumulated += delta
                            continuation.yield(cleanStreamedPolishText(accumulated))
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    /// 一次性异步润色单楼并在流结束后执行平台预算兜底校验（绝不返回超限文本）。
    static func polishPost(
        _ post: SocialThreadPost,
        platform: SocialThreadPlatform,
        numberingStyle: SocialThreadNumberingStyle,
        index: Int,
        total: Int,
        mode: SocialThreadPolishMode = .condense,
        config: ProviderConfig,
        apiKey: String,
        client: (any LLMClient)? = nil
    ) async throws -> SocialThreadPost {
        var latest = ""
        for try await snapshot in streamPolishPost(
            post,
            platform: platform,
            numberingStyle: numberingStyle,
            index: index,
            total: total,
            mode: mode,
            config: config,
            apiKey: apiKey,
            client: client
        ) {
            latest = snapshot
        }

        let cleaned = cleanStreamedPolishText(latest)
        guard !cleaned.isEmpty else {
            return condensePostLocally(
                post,
                platform: platform,
                numberingStyle: numberingStyle,
                index: index,
                total: total
            )
        }

        var updated = post
        updated.body = cleaned
        if updated.meter(platform: platform, index: index, total: total, numbering: numberingStyle).isOverLimit {
            return condensePostLocally(
                updated,
                platform: platform,
                numberingStyle: numberingStyle,
                index: index,
                total: total
            )
        }
        return updated
    }

    /// 清理流式润色结果外层可能残留的引号或围栏。
    private static func cleanStreamedPolishText(_ raw: String) -> String {
        var s = normalizeLineEndings(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("```") {
            let lines = s.components(separatedBy: "\n")
            if lines.count >= 2 {
                let droppedFirst = lines.dropFirst()
                let trimmedLines = droppedFirst.last?.trimmingCharacters(in: .whitespaces) == "```"
                    ? Array(droppedFirst.dropLast())
                    : Array(droppedFirst)
                s = trimmedLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if s.count >= 2,
           (s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("“") && s.hasSuffix("”")) {
            s = String(s.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return s
    }

    // MARK: - 多模型分歧提取内部辅助

    private static func classifyModelPolarity(_ rawText: String) -> ModelPolarity {
        let head = String(stripRedundantFillers(rawText).prefix(120)).lowercased()
        let negativeSignals = [
            "不能", "不建议", "不要", "反对", "不推荐", "别吃", "风险高", "不适合",
            "倒掉", "避免", "不值得", "no,", "don't", "do not", "not recommended", "avoid"
        ]
        let conditionalSignals = [
            "取决于", "看情况", "视情况", "分场景", "有条件", "谨慎", "一方面", "depends", "it depends"
        ]
        let positiveSignals = [
            "可以", "建议", "推荐", "支持", "值得", "可行", "能吃", "能。", "能，",
            "应该", "首选", "强烈推荐", "yes,", "recommend", "worth it"
        ]

        if negativeSignals.contains(where: { head.contains($0) }) {
            return .negative
        }
        if conditionalSignals.contains(where: { head.contains($0) }) {
            return .conditional
        }
        if positiveSignals.contains(where: { head.contains($0) }) {
            return .positive
        }
        return .conditional
    }

    private static func extractSharpArgument(from rawText: String) -> String {
        let cleaned = stripRedundantFillers(rawText)
        let allSentences = splitIntoSentences(cleaned)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !allSentences.isEmpty else { return cleaned }

        // 跳过「好的，以下为您分析：」等低信息量 AI 垫句，直取最有锋芒的观点句
        let substantive = allSentences.filter { !SocialTextSanitizer.isAIPreambleOrPlaceholder($0) }
        let sentences = substantive.isEmpty ? allSentences : substantive

        // 优先保留前 2 句核心论断与依据，保持观点犀利不拖沓
        if sentences.count == 1 {
            return sentences[0]
        }
        let first = sentences[0]
        let second = sentences[1]
        let sep = endsWithCJKPunctuation(first) ? "" : " "
        return first + sep + second
    }

    private static func buildCampSplitSummary(
        positive: [ExtractedModelStance],
        negative: [ExtractedModelStance],
        conditional: [ExtractedModelStance],
        total: Int
    ) -> String {
        var parts: [String] = []
        if !negative.isEmpty {
            let names = negative.count == 1 ? negative[0].modelName : "\(negative.count) 家"
            parts.append("\(names)明确反对")
        }
        if !positive.isEmpty {
            let names = positive.count == 1 ? positive[0].modelName : "\(positive.count) 家"
            parts.append("\(names)力挺可行")
        }
        if !conditional.isEmpty {
            let names = conditional.count == 1 ? conditional[0].modelName : "\(conditional.count) 家"
            parts.append("\(names)主张看场景")
        }
        if parts.isEmpty {
            return "\(total) 家观点各有侧重"
        }
        return parts.joined(separator: " vs ")
    }

    private static func buildMultiModelClosingPost(
        stances: [ExtractedModelStance],
        chairSummary: String?,
        hasDisagreement: Bool,
        bodyBudget: Int,
        platform: SocialThreadPlatform
    ) -> String {
        let votePrompt: String
        if hasDisagreement {
            let candidates = stances.prefix(4).enumerated().map { idx, s in
                "\(idx + 1).\(s.modelName)"
            }.joined(separator: " / ")
            votePrompt = "\n\n🗳️ 投票：你站哪位 AI？（\(candidates)）评论区打编号👇"
        } else {
            votePrompt = "\n\n🗳️ 投票：你认同这次 \(stances.count) 个 AI 的一致结论吗？赞同扣 1，有反例评论区踢馆👇"
        }

        let cleanedChair = chairSummary.map { stripRedundantFillers($0) } ?? ""
        let summaryPrefix = cleanedChair.isEmpty ? "📌 总结：" : "⚖️ 主席裁决："
        let summarySource = cleanedChair.isEmpty
            ? "多数派强调底线风控，少数派提供了不同视角的破局思路，结合自身约束做选择最稳。"
            : extractSharpArgument(from: cleanedChair)

        let fixedWeight = measureWeight(summaryPrefix + votePrompt, platform: platform)
        let available = max(20, bodyBudget - fixedWeight)
        let fittedSummary = truncatePreservingURLs(
            summarySource,
            maxWeight: available,
            platform: platform,
            ellipsis: "…"
        )
        return fitWithinBudget(summaryPrefix + fittedSummary + votePrompt, bodyBudget: bodyBudget, platform: platform)
    }

    private static func generateMultiModelHookCandidates(
        shortTopic: String,
        modelCount: Int,
        splitSummary: String,
        hasDisagreement: Bool,
        bodyBudget: Int,
        platform: SocialThreadPlatform
    ) -> [SocialThreadHookCandidate] {
        let raw: [(SocialThreadHookCandidate.Style, String)] = [
            (
                .suspense,
                "我把「\(shortTopic)」同时抛给 \(modelCount) 个顶级 AI，结果评论区要炸了👇\n\n为什么只有 1 家敢唱反调？往下看各家原话："
            ),
            (
                .numericContrast,
                "实测 \(modelCount) 个 AI 同题交锋（\(splitSummary)）！关于「\(shortTopic)」，1 串看清到底谁在说人话、谁在打太极👇"
            ),
            (
                .counterIntuitive,
                hasDisagreement
                    ? "反常识！以为 AI 答案都差不多？面对「\(shortTopic)」，\(modelCount) 个 AI 直接吵翻天，少数派的理由反而最戳心👇"
                    : "反常识！平时爱互怼的 \(modelCount) 个 AI，面对「\(shortTopic)」居然罕见全票一致，但真正值钱的是它们各自不同的底牌👇"
            )
        ]

        return raw.map { style, text in
            let fitted = fitWithinBudget(text, bodyBudget: bodyBudget, platform: platform)
            return SocialThreadHookCandidate(
                style: style,
                text: fitted,
                analysis: evaluateHook(fitted)
            )
        }
    }
}
