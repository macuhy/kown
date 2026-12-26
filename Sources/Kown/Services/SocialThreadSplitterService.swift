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
        suspense += min(20, suspenseHits * 8)
        if trimmed.contains("？") || trimmed.contains("?") {
            suspense += 8
        }
        if trimmed.contains("👇") || trimmed.contains("🧵") || trimmed.contains("↓") || trimmed.contains("…") {
            suspense += 7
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
                "反常识暴击：关于「\(shortTopic)」，大多数人以为对的做法其实正好相反！\n\n别再踩坑了，一串拆透底层逻辑与可执行清单👇"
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
            let joined = paragraphLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                blocks.append(.paragraph(joined))
            }
            paragraphLines.removeAll()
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
        var result = normalizeLineEndings(text)
        let fillers = [
            "值得注意的是，", "值得注意的是,", "需要注意的是，", "需要注意的是,",
            "总而言之，", "综上所述，", "其实说白了，", "事实上，",
            "简单来说，", "换句话说，", "毫无疑问，"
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
}
