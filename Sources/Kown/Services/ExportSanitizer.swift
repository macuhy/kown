import Foundation

/// SafeShare 导出与发布脱敏选项。
///
/// 默认开启（`enabled = true`），覆盖手机号、邮箱、身份证、银行卡、人名以及常见 API Key / Token，
/// 彻底堵住导出 Markdown / HTML / JSON / CSV 或公开 GitHub Pages 发布时误泄敏感信息的风险。
struct ExportSanitizationOptions: Equatable, Sendable {
    var enabled: Bool
    var redactPhone: Bool
    var redactEmail: Bool
    var redactIDCard: Bool
    var redactBankCard: Bool
    var redactName: Bool
    var redactPlace: Bool
    var redactOrg: Bool
    /// 额外拦截常见云厂商 API Key / GitHub Token（`sk-`、`sk-ant-`、`AIza`、`ghp_` 等）。
    var redactSecrets: Bool

    init(
        enabled: Bool = true,
        redactPhone: Bool = true,
        redactEmail: Bool = true,
        redactIDCard: Bool = true,
        redactBankCard: Bool = true,
        redactName: Bool = true,
        redactPlace: Bool = false,
        redactOrg: Bool = false,
        redactSecrets: Bool = true
    ) {
        self.enabled = enabled
        self.redactPhone = redactPhone
        self.redactEmail = redactEmail
        self.redactIDCard = redactIDCard
        self.redactBankCard = redactBankCard
        self.redactName = redactName
        self.redactPlace = redactPlace
        self.redactOrg = redactOrg
        self.redactSecrets = redactSecrets
    }

    /// 默认安全配置：保护手机号 / 邮箱 / 身份证 / 银行卡 / 人名 / 密钥。
    static let safeDefault = ExportSanitizationOptions()

    /// 严格模式：额外脱敏地名与机构名。
    static let strict = ExportSanitizationOptions(
        enabled: true,
        redactPhone: true,
        redactEmail: true,
        redactIDCard: true,
        redactBankCard: true,
        redactName: true,
        redactPlace: true,
        redactOrg: true,
        redactSecrets: true
    )

    /// 关闭脱敏（显式导出原文时使用）。
    static let disabled = ExportSanitizationOptions(enabled: false)

    /// 映射到 `PIIRedactor.Settings`。
    var piiSettings: PIIRedactor.Settings {
        PIIRedactor.Settings(
            enabled: enabled,
            phone: redactPhone,
            email: redactEmail,
            idCard: redactIDCard,
            bank: redactBankCard,
            name: redactName,
            place: redactPlace,
            org: redactOrg
        )
    }
}

/// SafeShare 脱敏统计报告：记录总命中次数及各敏感类别分布。
struct ExportSanitizationReport: Equatable, Sendable {
    /// 命中的敏感片段总次数（含重复出现）。
    var totalHits: Int
    /// 按类别统计的命中次数（如 `["电话": 2, "邮箱": 1, "人名": 1, "密钥": 1]`）。
    var countsByCategory: [String: Int]
    /// 本次导出是否启用了脱敏保护。
    var sanitizationEnabled: Bool

    static let clean = ExportSanitizationReport(totalHits: 0, countsByCategory: [:], sanitizationEnabled: true)

    static let bypassed = ExportSanitizationReport(totalHits: 0, countsByCategory: [:], sanitizationEnabled: false)

    var hasSensitiveContent: Bool { totalHits > 0 }

    /// 面向 UI 与页脚的中文摘要。
    var summaryText: String {
        guard sanitizationEnabled else { return "已关闭 SafeShare 脱敏保护（原文输出）" }
        guard totalHits > 0 else { return "SafeShare 安全检查通过 · 未检出敏感信息" }
        let order = ["密钥", "身份证", "银行卡", "电话", "邮箱", "人名", "机构名", "地名"]
        let sortedKeys = countsByCategory.keys.sorted { a, b in
            let ia = order.firstIndex(of: a) ?? Int.max
            let ib = order.firstIndex(of: b) ?? Int.max
            if ia != ib { return ia < ib }
            return a < b
        }
        let breakdown = sortedKeys.compactMap { key -> String? in
            guard let count = countsByCategory[key], count > 0 else { return nil }
            return "\(key) ×\(count)"
        }.joined(separator: "、")
        return "SafeShare 已自动脱敏 \(totalHits) 处敏感信息（\(breakdown)）"
    }

    mutating func merge(_ other: ExportSanitizationReport) {
        totalHits += other.totalHits
        for (k, v) in other.countsByCategory where v > 0 {
            countsByCategory[k, default: 0] += v
        }
        sanitizationEnabled = sanitizationEnabled || other.sanitizationEnabled
    }
}

/// 单段文本的 SafeShare 脱敏结果。
struct ExportSanitizationResult: Equatable, Sendable {
    let text: String
    let report: ExportSanitizationReport
}

/// SafeShare 导出与发布脱敏安检阀。
///
/// 将 `PIIRedactor` 统一接入 `ConversationExporter`、`HTMLExporter`、`InteractiveBattleHTMLExporter`、
/// `TableDataExporter`、`.kownbot` 打包导出与 `GitHubPagesPublisher`，默认自动脱敏并输出敏感项统计。
enum ExportSanitizer {
    /// UserDefaults 开关 key（未设置时默认 `true` —— 导出/发布默认受保护）。
    static let defaultEnabledKey = "kown.export.safeShare.enabled"
    static let redactNameKey = "kown.export.safeShare.name"
    static let redactPlaceKey = "kown.export.safeShare.place"
    static let redactOrgKey = "kown.export.safeShare.org"
    static let redactSecretsKey = "kown.export.safeShare.secrets"

    /// 当前用户默认导出脱敏开关（默认 `true`）。
    static var isDefaultEnabled: Bool {
        get {
            (UserDefaults.standard.object(forKey: defaultEnabledKey) as? Bool) ?? true
        }
        set {
            UserDefaults.standard.set(newValue, forKey: defaultEnabledKey)
        }
    }

    /// 读取当前全局默认 SafeShare 选项。
    static var defaultOptions: ExportSanitizationOptions {
        let ud = UserDefaults.standard
        func flag(_ key: String, default def: Bool) -> Bool {
            (ud.object(forKey: key) as? Bool) ?? def
        }
        return ExportSanitizationOptions(
            enabled: flag(defaultEnabledKey, default: true),
            redactPhone: true,
            redactEmail: true,
            redactIDCard: true,
            redactBankCard: true,
            redactName: flag(redactNameKey, default: true),
            redactPlace: flag(redactPlaceKey, default: false),
            redactOrg: flag(redactOrgKey, default: false),
            redactSecrets: flag(redactSecretsKey, default: true)
        )
    }

    // MARK: - 文本脱敏

    /// 对纯文本 / Markdown / HTML 正文执行 SafeShare 脱敏并返回统计报告。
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

        var secretMap: [String: String] = [:]
        var piiMap = PIIRedactor.RedactionMap()
        return sanitize(text, options: options, piiMap: &piiMap, secretMap: &secretMap)
    }

    /// 仅扫描敏感信息命中情况，不改动原文（用于发布前预览安检）。
    static func inspect(
        _ text: String,
        options: ExportSanitizationOptions = .safeDefault
    ) -> ExportSanitizationReport {
        sanitize(text, options: options).report
    }

    // MARK: - 整会话脱敏（跨轮次共享同一份映射，保证占位符编号一致）

    /// 对整个 `Conversation` 的全部文本字段执行 SafeShare 脱敏。
    static func sanitizeConversation(
        _ conversation: Conversation,
        options: ExportSanitizationOptions = .safeDefault
    ) -> (conversation: Conversation, report: ExportSanitizationReport) {
        guard options.enabled else {
            return (conversation, .bypassed)
        }

        var piiMap = PIIRedactor.RedactionMap()
        var secretMap: [String: String] = [:]
        var aggregate = ExportSanitizationReport.clean

        func clean(_ input: String) -> String {
            guard !input.isEmpty else { return input }
            let res = sanitize(input, options: options, piiMap: &piiMap, secretMap: &secretMap)
            aggregate.merge(res.report)
            return res.text
        }

        func cleanOptional(_ input: String?) -> String? {
            guard let input else { return nil }
            return clean(input)
        }

        var copy = conversation
        copy.title = clean(copy.title)
        copy.contextSummary = cleanOptional(copy.contextSummary)
        copy.compressedContextSummary = cleanOptional(copy.compressedContextSummary)
        copy.systemPrompt = cleanOptional(copy.systemPrompt)
        copy.tags = copy.tags.map { clean($0) }

        copy.turns = copy.turns.map { turn in
            var t = turn
            t.prompt = clean(t.prompt)
            t.systemPrompt = clean(t.systemPrompt)
            t.responses = t.responses.mapValues { clean($0) }
            t.errors = t.errors.mapValues { clean($0) }
            t.chairSummary = cleanOptional(t.chairSummary)
            t.chairError = cleanOptional(t.chairError)
            t.summaryText = cleanOptional(t.summaryText)
            t.summaryError = cleanOptional(t.summaryError)
            t.routeNote = cleanOptional(t.routeNote)

            if let reasoning = t.reasoningByProvider {
                t.reasoningByProvider = reasoning.mapValues { clean($0) }
            }

            if var votes = t.councilVotes {
                votes.rationale = clean(votes.rationale)
                t.councilVotes = votes
            }

            if var verdict = t.compareVerdict {
                verdict.rationale = clean(verdict.rationale)
                t.compareVerdict = verdict
            }

            if var analysis = t.consensusAnalysis {
                analysis.agreements = analysis.agreements.map { clean($0) }
                analysis.disagreements = analysis.disagreements.map { clean($0) }
                if let points = analysis.disagreementPoints {
                    analysis.disagreementPoints = points.map { pt in
                        ConsensusDisagreement(
                            point: clean(pt.point),
                            positions: pt.positions.map {
                                ConsensusDisagreement.Position(model: $0.model, stance: clean($0.stance))
                            }
                        )
                    }
                }
                t.consensusAnalysis = analysis
            }

            if var synth = t.synthesizedConclusion {
                synth.text = clean(synth.text)
                synth.rationale = clean(synth.rationale)
                t.synthesizedConclusion = synth
            }

            if var rev = t.selfRevision {
                rev.critique = clean(rev.critique)
                rev.revised = clean(rev.revised)
                t.selfRevision = rev
            }

            if var fc = t.factCheck {
                fc.claims = fc.claims.map { c in
                    FactCheckResult.Claim(
                        claim: clean(c.claim),
                        verdict: c.verdict,
                        note: clean(c.note),
                        sources: c.sources
                    )
                }
                t.factCheck = fc
            }

            if var rt = t.redTeamResult {
                rt.verdict = clean(rt.verdict)
                rt.attacks = rt.attacks.map { a in
                    RedTeamResult.Attack(
                        claim: clean(a.claim),
                        kind: a.kind,
                        attack: clean(a.attack),
                        defense: clean(a.defense),
                        resolution: a.resolution
                    )
                }
                t.redTeamResult = rt
            }

            if var relay = t.relayResult {
                relay.stages = relay.stages.map { s in
                    var stage = s
                    stage.text = clean(stage.text)
                    stage.error = cleanOptional(stage.error)
                    return stage
                }
                t.relayResult = relay
            }

            if let rounds = t.debateRounds {
                t.debateRounds = rounds.map { round in
                    var r = round
                    r.title = clean(r.title)
                    r.responses = r.responses.mapValues { clean($0) }
                    r.errors = r.errors.mapValues { clean($0) }
                    return r
                }
            }

            if let tRounds = t.tournamentRounds {
                t.tournamentRounds = tRounds.map { round in
                    var r = round
                    r.title = clean(r.title)
                    r.matches = r.matches.map { match in
                        var m = match
                        m.rationale = clean(m.rationale)
                        m.error = cleanOptional(m.error)
                        return m
                    }
                    return r
                }
            }

            return t
        }

        return (copy, aggregate)
    }

    // MARK: - 内部管线

    /// 常见 API Key / Secret 正则（先于 PII 脱敏，防止密钥中数字段被误判为电话/卡号）。
    private static let secretPatterns: [String] = [
        #"sk-ant-[A-Za-z0-9_\-]{12,}"#,
        #"sk-or-v1-[A-Za-z0-9_\-]{12,}"#,
        #"sk-or-[A-Za-z0-9_\-]{12,}"#,
        #"sk-proj-[A-Za-z0-9_\-]{12,}"#,
        #"sk-svcacct-[A-Za-z0-9_\-]{12,}"#,
        #"sk-[A-Za-z0-9_\-]{20,}"#,
        #"AIza[0-9A-Za-z_\-]{20,}"#,
        #"ghp_[A-Za-z0-9]{20,}"#,
        #"github_pat_[A-Za-z0-9_]{20,}"#,
        #"xai-[A-Za-z0-9_\-]{20,}"#,
        #"gsk_[A-Za-z0-9_\-]{20,}"#,
    ]

    private static func sanitize(
        _ text: String,
        options: ExportSanitizationOptions,
        piiMap: inout PIIRedactor.RedactionMap,
        secretMap: inout [String: String]
    ) -> ExportSanitizationResult {
        var working = text
        var counts: [String: Int] = [:]

        // 1) 密钥 / Token 拦截
        if options.redactSecrets {
            let secretRes = redactSecrets(in: working, secretMap: &secretMap)
            working = secretRes.text
            if secretRes.hits > 0 {
                counts["密钥", default: 0] += secretRes.hits
            }
        }

        // 2) PIIRedactor 脱敏（手机号 / 邮箱 / 身份证 / 银行卡 / 人名 / 地名 / 机构名）
        let piiSettings = options.piiSettings
        if piiSettings.active {
            let beforePlaceholders = countPlaceholders(in: working, categories: PIIRedactor.Category.allCases)
            let (redacted, updatedMap) = PIIRedactor.redact(working, settings: piiSettings, map: piiMap)
            piiMap = updatedMap
            working = redacted
            let afterPlaceholders = countPlaceholders(in: working, categories: PIIRedactor.Category.allCases)
            for category in PIIRedactor.Category.allCases {
                let delta = max(0, (afterPlaceholders[category.label] ?? 0) - (beforePlaceholders[category.label] ?? 0))
                if delta > 0 {
                    counts[category.label, default: 0] += delta
                }
            }
        }

        let total = counts.values.reduce(0, +)
        let report = ExportSanitizationReport(
            totalHits: total,
            countsByCategory: counts,
            sanitizationEnabled: true
        )
        return ExportSanitizationResult(text: working, report: report)
    }

    private static func redactSecrets(
        in text: String,
        secretMap: inout [String: String]
    ) -> (text: String, hits: Int) {
        var ranges: [NSRange] = []
        let fullRange = NSRange(location: 0, length: (text as NSString).length)
        for pattern in secretPatterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            for match in regex.matches(in: text, options: [], range: fullRange) {
                if match.range.length > 0 {
                    ranges.append(match.range)
                }
            }
        }
        guard !ranges.isEmpty else { return (text, 0) }

        // 去重重叠区间：优先保留更长的匹配
        var deduped: [NSRange] = []
        for range in ranges.sorted(by: { $0.length > $1.length }) {
            let overlaps = deduped.contains { NSIntersectionRange($0, range).length > 0 }
            if !overlaps { deduped.append(range) }
        }

        let sortedAsc = deduped.sorted { $0.location < $1.location }
        let ns = text as NSString
        var replacements: [(NSRange, String)] = []
        for range in sortedAsc {
            let raw = ns.substring(with: range)
            let placeholder: String
            if let existing = secretMap[raw] {
                placeholder = existing
            } else {
                placeholder = "[密钥\(secretMap.count + 1)]"
                secretMap[raw] = placeholder
            }
            replacements.append((range, placeholder))
        }

        let mutable = NSMutableString(string: text)
        for (range, placeholder) in replacements.sorted(by: { $0.0.location > $1.0.location }) {
            mutable.replaceCharacters(in: range, with: placeholder)
        }
        return (mutable as String, replacements.count)
    }

    /// 统计文本中各 PII 占位符（如 `[电话1]`、`[邮箱2]`）的出现次数，用于精准计量本次新增命中。
    private static func countPlaceholders(
        in text: String,
        categories: [PIIRedactor.Category]
    ) -> [String: Int] {
        guard !text.isEmpty else { return [:] }
        var result: [String: Int] = [:]
        let nsRange = NSRange(location: 0, length: (text as NSString).length)
        for cat in categories {
            let escaped = NSRegularExpression.escapedPattern(for: cat.label)
            let pattern = "\\[\(escaped)\\d+\\]"
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let matches = regex.numberOfMatches(in: text, options: [], range: nsRange)
                if matches > 0 {
                    result[cat.label] = matches
                }
            }
        }
        return result
    }
}
