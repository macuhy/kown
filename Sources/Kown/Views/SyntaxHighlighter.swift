import SwiftUI

/// 轻量原生代码高亮:正则把注释 / 字符串 / 数字 / 关键字 / 注解着色成 `AttributedString`。
/// 不引第三方(避免带 JS 资源 + Bundle.module 风险),覆盖常见语言;未知语言回退到
/// 「字符串 + 注释 + 数字」通用高亮,关键字留空。
@MainActor
enum SyntaxHighlighter {
    /// 超过此长度的代码块不高亮(直接返回纯文本),避免大块正则开销。
    nonisolated static let maxChars = 20_000
    /// Markdown 闭合代码块默认内联语法着色的字数上限（流式态始终跳过高亮以保证零开销）。
    nonisolated static let inlineHighlightMaxChars = 12_000

    private struct CacheKey: Hashable {
        let code: String
        let language: String
        let isDark: Bool
    }

    private static var highlightCache: [CacheKey: AttributedString] = [:]
    private static var highlightCacheOrder: [CacheKey] = []
    private static let cacheCapacity = 64

    static var cacheCountForTesting: Int { highlightCache.count }

    static func resetCacheForTesting() {
        highlightCache.removeAll(keepingCapacity: false)
        highlightCacheOrder.removeAll(keepingCapacity: false)
    }

    /// 判定 Markdown 代码块是否满足语法着色条件：仅非流式、围栏已闭合且在字数上限内才启用高亮。
    nonisolated static func canHighlightInMarkdown(
        code: String,
        isStreaming: Bool,
        isClosed: Bool
    ) -> Bool {
        guard !isStreaming, isClosed else { return false }
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return code.count <= inlineHighlightMaxChars
    }

    /// 判断给定语言标识是否命中了专用语言规则（而非通用回退）。
    static func supportsLanguage(_ language: String?) -> Bool {
        let norm = (language ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return LangSpec.supportedNormalizedLanguages.contains(norm)
    }

    static func highlight(_ code: String, language: String?) -> AttributedString {
        highlight(code, language: language, colorScheme: .light)
    }

    static func highlight(_ code: String, language: String?, colorScheme: ColorScheme) -> AttributedString {
        guard code.count <= maxChars else { return AttributedString(code) }
        let spec = LangSpec.forLanguage(language)
        guard let regex = spec.regex else { return AttributedString(code) }
        let isDark = (colorScheme == .dark)

        let ns = code as NSString
        var result = AttributedString()
        var last = 0
        regex.enumerateMatches(in: code, range: NSRange(location: 0, length: ns.length)) { match, _, _ in
            guard let match, match.range.length > 0 else { return }
            // 未匹配的间隙保持默认色
            if match.range.location > last {
                result.append(AttributedString(ns.substring(with: NSRange(location: last, length: match.range.location - last))))
            }
            let token = ns.substring(with: match.range)
            var seg = AttributedString(token)
            seg.foregroundColor = color(for: match, spec: spec, isDark: isDark)
            result.append(seg)
            last = match.range.location + match.range.length
        }
        if last < ns.length {
            result.append(AttributedString(ns.substring(from: last)))
        }
        return result
    }

    /// 带 64 容量 LRU 缓存的高亮入口（供静态历史 Markdown 代码块复用，避免滚动重绘重复跑正则）。
    static func highlightCached(
        _ code: String,
        language: String?,
        colorScheme: ColorScheme
    ) -> AttributedString {
        guard code.count <= maxChars else { return AttributedString(code) }
        let normLang = (language ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let key = CacheKey(code: code, language: normLang, isDark: colorScheme == .dark)
        if let cached = highlightCache[key] {
            if let idx = highlightCacheOrder.firstIndex(of: key), idx != highlightCacheOrder.count - 1 {
                highlightCacheOrder.remove(at: idx)
                highlightCacheOrder.append(key)
            }
            return cached
        }
        let highlighted = highlight(code, language: language, colorScheme: colorScheme)
        if highlightCacheOrder.count >= cacheCapacity {
            let oldest = highlightCacheOrder.removeFirst()
            highlightCache.removeValue(forKey: oldest)
        }
        highlightCache[key] = highlighted
        highlightCacheOrder.append(key)
        return highlighted
    }

    static func compiledPattern(forLanguage language: String?) -> String? {
        LangSpec.forLanguage(language).regex?.pattern
    }

    private static func color(for match: NSTextCheckingResult, spec: LangSpec, isDark: Bool) -> Color {
        // 命中的组决定颜色:1=comment 2=string 3=number 4=keyword(可选) 5=attribute/property(可选)
        if match.numberOfRanges > 1, match.range(at: 1).location != NSNotFound {
            return isDark ? Palette.darkComment : Palette.comment
        }
        if match.numberOfRanges > 2, match.range(at: 2).location != NSNotFound {
            return isDark ? Palette.darkString : Palette.string
        }
        if match.numberOfRanges > 3, match.range(at: 3).location != NSNotFound {
            return isDark ? Palette.darkNumber : Palette.number
        }
        if spec.hasKeywordGroup, match.numberOfRanges > spec.keywordGroupIndex,
           match.range(at: spec.keywordGroupIndex).location != NSNotFound {
            return isDark ? Palette.darkKeyword : Palette.keyword
        }
        if spec.hasAttributeGroup, match.numberOfRanges > spec.attributeGroupIndex,
           match.range(at: spec.attributeGroupIndex).location != NSNotFound {
            return isDark ? Palette.darkAttribute : Palette.attribute
        }
        return Palette.plain
    }

    enum Palette {
        static let plain = Color.primary
        static let comment = Color.secondary
        static let string = Color(red: 0.77, green: 0.25, blue: 0.22)
        static let number = Color(red: 0.73, green: 0.43, blue: 0.08)
        static let keyword = Color(red: 0.52, green: 0.26, blue: 0.76)
        static let attribute = Color(red: 0.12, green: 0.48, blue: 0.68)

        static let darkComment = Color.secondary
        static let darkString = Color(red: 0.96, green: 0.53, blue: 0.48)
        static let darkNumber = Color(red: 0.95, green: 0.72, blue: 0.36)
        static let darkKeyword = Color(red: 0.78, green: 0.58, blue: 0.98)
        static let darkAttribute = Color(red: 0.44, green: 0.79, blue: 0.96)
    }
}

/// 一门语言的高亮规格 —— 行注释前缀 + 关键字集 + 可选注解/属性模式,编译成一个组合正则(组顺序固定)。
@MainActor
private struct LangSpec {
    private static var specCache: [String: LangSpec] = [:]

    static let supportedNormalizedLanguages: Set<String> = [
        "swift",
        "js", "javascript", "ts", "typescript", "tsx", "jsx", "mjs", "cjs",
        "python", "py", "python3",
        "go", "golang",
        "rust", "rs",
        "java", "kotlin", "kt",
        "c", "cpp", "c++", "h", "hpp", "cc", "objc", "objective-c", "m", "mm",
        "bash", "sh", "shell", "zsh", "fish",
        "sql", "postgres", "postgresql", "mysql", "sqlite",
        "json", "jsonc",
        "yaml", "yml", "toml", "ini", "conf",
        "ruby", "rb",
        "html", "xml", "svg",
        "css", "scss", "less",
        "dockerfile", "docker",
        "graphql", "gql"
    ]

    let lineComments: [String]   // 如 ["//"] / ["#"] / ["--"]
    let keywords: [String]
    let caseInsensitiveKeywords: Bool
    let extraCommentPattern: String?
    let attributePattern: String?
    let hasKeywordGroup: Bool
    let keywordGroupIndex: Int
    let hasAttributeGroup: Bool
    let attributeGroupIndex: Int
    let regex: NSRegularExpression?

    init(
        lineComments: [String],
        keywords: [String],
        caseInsensitiveKeywords: Bool = false,
        extraCommentPattern: String? = nil,
        attributePattern: String? = nil
    ) {
        self.lineComments = lineComments
        self.keywords = keywords
        self.caseInsensitiveKeywords = caseInsensitiveKeywords
        self.extraCommentPattern = extraCommentPattern
        self.attributePattern = attributePattern
        self.hasKeywordGroup = !keywords.isEmpty
        self.keywordGroupIndex = 4
        let hasAttr = !(attributePattern?.isEmpty ?? true)
        self.hasAttributeGroup = hasAttr
        self.attributeGroupIndex = hasKeywordGroup ? 5 : 4
        self.regex = LangSpec.compile(
            lineComments: lineComments,
            keywords: keywords,
            caseInsensitiveKeywords: caseInsensitiveKeywords,
            extraCommentPattern: extraCommentPattern,
            attributePattern: attributePattern
        )
    }

    /// 组合正则:组1 注释 | 组2 字符串 | 组3 数字 | 组4 关键字(仅非空) | 组5 注解/属性(仅非空)。
    /// 绝不生成空捕获组 `()`，杜绝 O(N²) 零宽匹配。
    private static func compile(
        lineComments: [String],
        keywords: [String],
        caseInsensitiveKeywords: Bool,
        extraCommentPattern: String?,
        attributePattern: String?
    ) -> NSRegularExpression? {
        var alts: [String] = []
        // 1) 注释:块注释 + 额外注释 + 各行注释前缀
        var commentAlts: [String] = ["/\\*[\\s\\S]*?\\*/"]
        if let extraCommentPattern, !extraCommentPattern.isEmpty {
            commentAlts.append(extraCommentPattern)
        }
        for c in lineComments {
            commentAlts.append(NSRegularExpression.escapedPattern(for: c) + "[^\\n]*")
        }
        alts.append("(" + commentAlts.joined(separator: "|") + ")")
        // 2) 字符串:双引号 / 单引号 / 反引号,允许转义
        alts.append("(\"(?:\\\\.|[^\"\\\\\\n])*\"|'(?:\\\\.|[^'\\\\\\n])*'|`(?:\\\\.|[^`\\\\])*`)")
        // 3) 数字(含十六进制 0xFF 与小数/下划线分隔)
        alts.append("(\\b(?:0[xX][0-9a-fA-F_]+|\\d[\\d_]*(?:\\.\\d+)?)\\b)")
        // 4) 关键字(仅非空时追加，绝不追加空捕获组 "()")
        if !keywords.isEmpty {
            let kw = keywords.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
            let prefix = caseInsensitiveKeywords ? "(?i)" : ""
            alts.append("(\(prefix)\\b(?:\(kw))\\b)")
        }
        // 5) 可选注解/属性/宏（如 @MainActor、#if、JSON 键、CSS 属性）
        if let attributePattern, !attributePattern.isEmpty {
            alts.append("(\(attributePattern))")
        }
        let pattern = alts.joined(separator: "|")
        return try? NSRegularExpression(pattern: pattern, options: [])
    }

    static func forLanguage(_ raw: String?) -> LangSpec {
        let lang = (raw ?? "").lowercased().trimmingCharacters(in: .whitespaces)
        if let cached = specCache[lang] {
            return cached
        }
        let spec = buildSpec(forNormalizedLanguage: lang)
        if specCache.count >= 64 {
            specCache.removeAll(keepingCapacity: true)
        }
        specCache[lang] = spec
        return spec
    }

    private static func buildSpec(forNormalizedLanguage lang: String) -> LangSpec {
        switch lang {
        case "swift":
            return LangSpec(
                lineComments: ["//"],
                keywords: [
                    "func","let","var","if","else","guard","return","struct","class","enum","protocol","extension",
                    "import","for","in","while","repeat","switch","case","default","break","continue","fallthrough",
                    "do","try","catch","throw","throws","rethrows","async","await","actor","init","deinit","self",
                    "Self","super","nil","true","false","public","private","internal","fileprivate","open","static",
                    "final","override","convenience","required","lazy","weak","unowned","some","any","where","as",
                    "is","defer","mutating","nonmutating","nonisolated","inout","typealias","associatedtype","Sendable"
                ],
                attributePattern: "@[A-Za-z_][A-Za-z0-9_]*|#[A-Za-z_][A-Za-z0-9_]*"
            )
        case "js","javascript","ts","typescript","tsx","jsx","mjs","cjs":
            return LangSpec(
                lineComments: ["//"],
                keywords: [
                    "function","let","const","var","if","else","return","for","while","switch","case","default","break",
                    "continue","class","extends","implements","new","this","super","import","export","from","async","await",
                    "try","catch","finally","throw","typeof","instanceof","keyof","infer","null","undefined","true","false",
                    "yield","interface","type","enum","public","private","protected","readonly","abstract","declare","as",
                    "of","in","do","void","never","unknown","any","string","number","boolean"
                ],
                attributePattern: "@[A-Za-z_][A-Za-z0-9_]*"
            )
        case "python","py","python3":
            return LangSpec(
                lineComments: ["#"],
                keywords: [
                    "def","class","if","elif","else","return","for","while","import","from","as","try","except","finally",
                    "raise","with","lambda","yield","async","await","pass","break","continue","global","nonlocal","in","is",
                    "not","and","or","None","True","False","self","cls","del","assert","match","case","type"
                ],
                attributePattern: "@[A-Za-z_][A-Za-z0-9_\\.]*"
            )
        case "go","golang":
            return LangSpec(lineComments: ["//"], keywords: [
                "func","var","const","if","else","return","for","range","switch","case","default","break","continue",
                "type","struct","interface","map","chan","go","defer","package","import","nil","true","false","select",
                "fallthrough","goto","make","new","len","cap","append","error","string","int","bool","any"])
        case "rust","rs":
            return LangSpec(
                lineComments: ["//"],
                keywords: [
                    "fn","let","mut","if","else","return","for","while","loop","match","struct","enum","trait","impl","pub",
                    "use","mod","const","static","self","Self","crate","super","async","await","move","ref","where","as",
                    "true","false","Some","None","Ok","Err","dyn","unsafe","extern","type","in"
                ],
                attributePattern: "#!?\\[[^\\]\\n]+\\]|\\b[a-z_][a-z0-9_]*!"
            )
        case "java","kotlin","kt":
            return LangSpec(
                lineComments: ["//"],
                keywords: [
                    "public","private","protected","class","interface","extends","implements","return","if","else","for",
                    "while","switch","case","default","break","continue","new","this","super","static","final","void","import",
                    "package","try","catch","finally","throw","throws","null","true","false","val","var","fun","when","object",
                    "data","sealed","suspend","override","companion","enum","record"
                ],
                attributePattern: "@[A-Za-z_][A-Za-z0-9_]*"
            )
        case "c","cpp","c++","h","hpp","cc","objc","objective-c","m","mm":
            return LangSpec(
                lineComments: ["//"],
                keywords: [
                    "int","char","float","double","long","short","unsigned","signed","void","bool","struct","enum","union",
                    "if","else","for","while","switch","case","default","break","continue","return","const","static","typedef",
                    "sizeof","include","define","class","public","private","protected","new","delete","nullptr","true","false",
                    "auto","namespace","template","typename","virtual","override","constexpr","using"
                ],
                attributePattern: "#[a-zA-Z_][a-zA-Z0-9_]*"
            )
        case "bash","sh","shell","zsh","fish":
            return LangSpec(
                lineComments: ["#"],
                keywords: [
                    "if","then","else","elif","fi","for","while","do","done","case","esac","function","return","in","export",
                    "local","echo","printf","cd","exit","source","set","unset","shift","read","trap","sudo","grep","awk","sed"
                ],
                attributePattern: "\\$[A-Za-z_][A-Za-z0-9_]*|\\$\\{[^\\}\\n]+\\}"
            )
        case "sql","postgres","postgresql","mysql","sqlite":
            return LangSpec(
                lineComments: ["--"],
                keywords: [
                    "SELECT","FROM","WHERE","JOIN","LEFT","RIGHT","INNER","OUTER","FULL","CROSS","ON","USING",
                    "GROUP","BY","ORDER","HAVING","LIMIT","OFFSET","FETCH","INSERT","INTO","VALUES","UPDATE","SET",
                    "DELETE","CREATE","TABLE","INDEX","VIEW","TRIGGER","ALTER","DROP","TRUNCATE","AS","AND","OR",
                    "NOT","NULL","IS","IN","EXISTS","CASE","WHEN","THEN","ELSE","END","DISTINCT","UNION","ALL",
                    "WITH","RECURSIVE","PRIMARY","KEY","FOREIGN","REFERENCES","DEFAULT","UNIQUE","CHECK","CONSTRAINT",
                    "BEGIN","COMMIT","ROLLBACK","ASC","DESC","LIKE","ILIKE","BETWEEN","TRUE","FALSE","COUNT","SUM",
                    "AVG","MIN","MAX","COALESCE","CAST","OVER","PARTITION"
                ],
                caseInsensitiveKeywords: true
            )
        case "json","jsonc":
            return LangSpec(
                lineComments: lang == "jsonc" ? ["//"] : [],
                keywords: ["true","false","null"]
            )
        case "yaml","yml","toml","ini","conf":
            return LangSpec(
                lineComments: ["#"],
                keywords: ["true","false","null","yes","no"],
                attributePattern: "^[ \\t]*[A-Za-z0-9_\\.\\-]+(?=[ \\t]*[:=])"
            )
        case "ruby","rb":
            return LangSpec(lineComments: ["#"], keywords: [
                "def","end","class","module","if","elsif","else","unless","return","do","while","for","in","case","when",
                "then","begin","rescue","ensure","yield","nil","true","false","self","require","attr_accessor","puts"])
        case "html","xml","svg":
            return LangSpec(
                lineComments: [],
                keywords: ["DOCTYPE","html","head","body","div","span","section","article","header","footer","main","nav","script","style","link","meta","button","input","form","table","thead","tbody","tr","th","td","svg","path"],
                extraCommentPattern: "<!--[\\s\\S]*?-->",
                attributePattern: "</?[A-Za-z][A-Za-z0-9:\\-]*"
            )
        case "css","scss","less":
            return LangSpec(
                lineComments: ["//"],
                keywords: ["important","none","auto","inherit","initial","unset","flex","grid","block","inline","relative","absolute","fixed","sticky","solid","dashed","transparent","var","calc","clamp"],
                attributePattern: "@[A-Za-z\\-]+|#[0-9a-fA-F]{3,8}\\b"
            )
        case "dockerfile","docker":
            return LangSpec(
                lineComments: ["#"],
                keywords: ["FROM","RUN","CMD","LABEL","EXPOSE","ENV","ADD","COPY","ENTRYPOINT","VOLUME","USER","WORKDIR","ARG","ONBUILD","HEALTHCHECK","SHELL","AS"],
                caseInsensitiveKeywords: true
            )
        case "graphql","gql":
            return LangSpec(
                lineComments: ["#"],
                keywords: ["query","mutation","subscription","fragment","on","type","interface","union","enum","input","scalar","extend","implements","directive","schema","true","false","null"],
                attributePattern: "@[A-Za-z_][A-Za-z0-9_]*"
            )
        default:
            // 未知语言:通用注释前缀 + 无关键字
            return LangSpec(lineComments: ["//", "#"], keywords: [])
        }
    }
}
