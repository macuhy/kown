import Foundation
import XCTest

/// 源码级 SwiftUI 泛型栈深防回归护栏：
///
/// 背景：iOS 真机（如 iPhone Duo Release `-O`）主线程栈上限约 1,008KB。当单个视图体连续堆叠大量
/// `.sheet` / `.alert` / `.fileImporter` / `.onChange` / `.overlay` 等修饰符而未做 `AnyView` 类型擦除时，
/// 会生成百层嵌套的 `ModifiedContent<ModifiedContent<...>>` 泛型类型，在 `__swift_instantiateConcreteTypeFromMangledNameV2`
/// 叠加 `AttributeGraph` 遍历时触发 `EXC_BAD_ACCESS (SIGSEGV)` 栈保护页击穿。
///
/// 本测试扫描 `Sources/Kown/Views/` 下所有 `.swift` 文件，并扩展覆盖 `Sources/Kown/KownApp.swift`、
/// `Sources/KownWatch`、`Sources/KownShare`、`ios/Widgets`、`ios/Keyboard`，确保：
/// 1) 所有次级高复杂度对话模式与工作台弹窗视图均保持极浅修饰符链（≤ 6 层，连续弹窗/导入器 ≤ 2 个）；
/// 2) 全仓任何视图文件均不得再引入超长未擦除修饰符链或批量堆叠 `.sheet` / `.alert` / `.fileImporter` 的回归。
final class SwiftUIStackDepthGuardTests: XCTestCase {

    // MARK: - Static Modifier Chain Scanner

    struct ModifierOccurrence: Equatable {
        let line: Int
        let name: String
    }

    struct ModifierChain: Equatable {
        let modifiers: [ModifierOccurrence]

        var startLine: Int { modifiers.first?.line ?? 0 }
        var endLine: Int { modifiers.last?.line ?? 0 }
        var count: Int { modifiers.count }

        var presentationModifiers: [ModifierOccurrence] {
            modifiers.filter { SwiftUIModifierChainScanner.presentationModifierNames.contains($0.name) }
        }

        var heavyModifiers: [ModifierOccurrence] {
            modifiers.filter { SwiftUIModifierChainScanner.heavyModifierNames.contains($0.name) }
        }

        var summary: String {
            modifiers.map { "\($0.name)@L\($0.line)" }.joined(separator: " -> ")
        }
    }

    struct FileScanReport {
        let relativePath: String
        let chains: [ModifierChain]
        let hasTypeErasureBoundary: Bool

        var maxChain: ModifierChain? {
            chains.max { $0.count < $1.count }
        }

        var maxPresentationChain: ModifierChain? {
            chains.max { $0.presentationModifiers.count < $1.presentationModifiers.count }
        }

        var maxHeavyChain: ModifierChain? {
            chains.max { $0.heavyModifiers.count < $1.heavyModifiers.count }
        }
    }

    enum SwiftUIModifierChainScanner {
        static let presentationModifierNames: Set<String> = [
            ".sheet",
            ".alert",
            ".fileImporter",
            ".popover",
            ".confirmationDialog",
            ".fullScreenCover"
        ]

        static let heavyModifierNames: Set<String> = presentationModifierNames.union([
            ".onChange",
            ".overlay",
            ".background",
            ".toolbar",
            ".safeAreaInset",
            ".onAppear",
            ".onDisappear",
            ".task",
            ".contextMenu"
        ])

        static let erasureModifierNames: Set<String> = [
            ".eraseToAnyView",
            ".kownEraseToAnyView",
            ".anyView"
        ]

        static func scan(source: String, relativePath: String = "<memory>") -> FileScanReport {
            let lines = source.components(separatedBy: .newlines)
            var braceDepth = 0
            var parenDepth = 0
            var activeChains: [Int: [ModifierOccurrence]] = [:]
            var finishedChains: [ModifierChain] = []
            var inBlockComment = false

            func flushChain(at depth: Int) {
                if let chain = activeChains[depth], !chain.isEmpty {
                    finishedChains.append(ModifierChain(modifiers: chain))
                }
                activeChains[depth] = []
            }

            for (index, rawLine) in lines.enumerated() {
                let lineNumber = index + 1
                let cleaned = stripComments(from: rawLine, inBlockComment: &inBlockComment)
                let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)

                if trimmed.isEmpty || trimmed.hasPrefix("#") {
                    continue
                }

                let leadingClosingBraces = trimmed.prefix { $0 == "}" }.count
                let effectiveDepth = max(0, braceDepth - leadingClosingBraces)

                if let modifierName = extractLeadingModifierName(from: trimmed, parenDepth: parenDepth) {
                    if erasureModifierNames.contains(modifierName) {
                        flushChain(at: effectiveDepth)
                    } else {
                        activeChains[effectiveDepth, default: []].append(
                            ModifierOccurrence(line: lineNumber, name: modifierName)
                        )
                    }
                } else if !isPureClosingLine(trimmed), parenDepth == 0 {
                    flushChain(at: effectiveDepth)
                }

                updateDelimiters(
                    in: cleaned,
                    braceDepth: &braceDepth,
                    parenDepth: &parenDepth,
                    onClosingBrace: { closingDepth in
                        flushChain(at: closingDepth)
                        activeChains.removeValue(forKey: closingDepth)
                    }
                )
            }

            for depth in activeChains.keys.sorted() {
                flushChain(at: depth)
            }

            // 在去注释后的代码上判定:注释里写着 `AnyView(` 不能冒充真正的类型擦除边界。
            let code = stripAllComments(from: source)
            let hasErasure = code.contains("AnyView(")
                || code.contains("eraseView(")
                || code.contains(".eraseToAnyView(")
                || code.contains(".kownEraseToAnyView(")
                || code.contains(".anyView(")

            return FileScanReport(
                relativePath: relativePath,
                chains: finishedChains,
                hasTypeErasureBoundary: hasErasure
            )
        }

        /// 逐行去掉 `//` 与 `/* */` 注释(字符串字面量内的保留),返回纯代码文本。
        static func stripAllComments(from source: String) -> String {
            var inBlockComment = false
            return source.components(separatedBy: .newlines)
                .map { stripComments(from: $0, inBlockComment: &inBlockComment) }
                .joined(separator: "\n")
        }

        private static func stripComments(from line: String, inBlockComment: inout Bool) -> String {
            var result = ""
            var i = line.startIndex
            var inString = false
            var escaped = false

            while i < line.endIndex {
                let ch = line[i]
                let next = line.index(after: i)

                if inBlockComment {
                    if ch == "*", next < line.endIndex, line[next] == "/" {
                        inBlockComment = false
                        i = line.index(after: next)
                    } else {
                        i = next
                    }
                    continue
                }

                if inString {
                    result.append(ch)
                    if escaped {
                        escaped = false
                    } else if ch == "\\" {
                        escaped = true
                    } else if ch == "\"" {
                        inString = false
                    }
                    i = next
                    continue
                }

                if ch == "\"" {
                    inString = true
                    result.append(ch)
                    i = next
                    continue
                }

                if ch == "/", next < line.endIndex {
                    let nextCh = line[next]
                    if nextCh == "/" {
                        break
                    }
                    if nextCh == "*" {
                        inBlockComment = true
                        i = line.index(after: next)
                        continue
                    }
                }

                result.append(ch)
                i = next
            }

            return result
        }

        private static func extractLeadingModifierName(from trimmed: String, parenDepth: Int) -> String? {
            guard !trimmed.hasPrefix("case "), !trimmed.hasPrefix("default") else {
                return nil
            }

            let startsWithClosingParenThenDot = trimmed.hasPrefix(").")
                || trimmed.range(of: #"^\)\s*\."#, options: .regularExpression) != nil
            guard parenDepth == 0 || startsWithClosingParenThenDot else {
                return nil
            }

            let pattern = #"^(?:[\}\)]\s*)*(\.[A-Za-z_][A-Za-z0-9_]*)\s*(?:\(|\{|$)"#
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
            let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
            guard let match = regex.firstMatch(in: trimmed, range: range),
                  match.numberOfRanges >= 2,
                  let nameRange = Range(match.range(at: 1), in: trimmed) else {
                return nil
            }
            return String(trimmed[nameRange])
        }

        private static func isPureClosingLine(_ trimmed: String) -> Bool {
            trimmed.allSatisfy { $0 == "}" || $0 == ")" || $0 == "," || $0 == " " || $0 == "\t" }
        }

        private static func updateDelimiters(
            in line: String,
            braceDepth: inout Int,
            parenDepth: inout Int,
            onClosingBrace: (Int) -> Void
        ) {
            var inString = false
            var escaped = false

            for ch in line {
                if inString {
                    if escaped {
                        escaped = false
                    } else if ch == "\\" {
                        escaped = true
                    } else if ch == "\"" {
                        inString = false
                    }
                    continue
                }
                if ch == "\"" {
                    inString = true
                    continue
                }
                switch ch {
                case "{":
                    braceDepth += 1
                case "}":
                    onClosingBrace(braceDepth)
                    braceDepth = max(0, braceDepth - 1)
                case "(":
                    parenDepth += 1
                case ")":
                    parenDepth = max(0, parenDepth - 1)
                default:
                    break
                }
            }
        }
    }

    // MARK: - Helpers

    private static var viewsRootURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // KownTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
            .appendingPathComponent("Sources/Kown/Views", isDirectory: true)
    }

    private static var repoRootURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // KownTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
    }

    private static func allSwiftFiles(under root: URL) throws -> [URL] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        var results: [URL] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            results.append(url)
        }
        return results.sorted { $0.path < $1.path }
    }

    private static func relativeViewPath(for fileURL: URL, root: URL) -> String {
        let rootPath = root.standardizedFileURL.path
        let filePath = fileURL.standardizedFileURL.path
        if filePath.hasPrefix(rootPath + "/") {
            return String(filePath.dropFirst(rootPath.count + 1))
        }
        return fileURL.lastPathComponent
    }

    // MARK: - 1. Hardened Secondary Views Strict Guard

    /// 第二路已加固的 11 个次级高复杂度对话模式与工作台弹窗视图：
    /// 强制要求单段未擦除修饰符链 ≤ 6、连续弹窗/导入器 ≤ 2、重型修饰符 ≤ 4，且包含显式类型擦除边界。
    private static let hardenedSecondaryViewPaths: [String] = [
        "Modes/CouncilTurnsView.swift",
        "Modes/CompareTurnsView.swift",
        "Modes/DebateTurnsView.swift",
        "Modes/TournamentTurnsView.swift",
        "Modes/StructuredTurnsView.swift",
        "ResponseColumnView.swift",
        "AgentRunCenterView.swift",
        "DeliverableStudioView.swift",
        "MeetingWorkflowView.swift",
        "RealtimeVoiceView.swift",
        "KnowledgeView.swift"
    ]

    func testHardenedSecondaryViewsEnforceShallowModifierChainsAndTypeErasure() throws {
        let root = Self.viewsRootURL
        var violations: [String] = []

        for relPath in Self.hardenedSecondaryViewPaths {
            let fileURL = root.appendingPathComponent(relPath)
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: fileURL.path),
                "Missing expected hardened view file: Sources/Kown/Views/\(relPath)"
            )
            let source = try String(contentsOf: fileURL, encoding: .utf8)
            let report = SwiftUIModifierChainScanner.scan(source: source, relativePath: relPath)

            if !report.hasTypeErasureBoundary {
                violations.append(
                    "[\(relPath)] 缺少 AnyView / eraseView 类型擦除边界，请在高复杂度视图体中分段截断泛型嵌套。"
                )
            }

            if let longest = report.maxChain, longest.count > 6 {
                violations.append(
                    "[\(relPath):L\(longest.startLine)-L\(longest.endLine)] 连续修饰符链长达 \(longest.count) 层（阈值 ≤ 6）：\(longest.summary)"
                )
            }

            if let deepestPresentation = report.maxPresentationChain,
               deepestPresentation.presentationModifiers.count > 2 {
                let mods = deepestPresentation.presentationModifiers.map { "\($0.name)@L\($0.line)" }.joined(separator: ", ")
                violations.append(
                    "[\(relPath):L\(deepestPresentation.startLine)-L\(deepestPresentation.endLine)] 连续堆叠 \(deepestPresentation.presentationModifiers.count) 个弹窗/导入器修饰符（阈值 ≤ 2）：\(mods)"
                )
            }

            if let deepestHeavy = report.maxHeavyChain,
               deepestHeavy.heavyModifiers.count > 4 {
                let mods = deepestHeavy.heavyModifiers.map { "\($0.name)@L\($0.line)" }.joined(separator: ", ")
                violations.append(
                    "[\(relPath):L\(deepestHeavy.startLine)-L\(deepestHeavy.endLine)] 连续堆叠 \(deepestHeavy.heavyModifiers.count) 个重型修饰符（阈值 ≤ 4）：\(mods)"
                )
            }
        }

        XCTAssertTrue(
            violations.isEmpty,
            "次级视图栈深护栏检测到违规，请使用 eraseView(...) 或 AnyView(...) 分段截断修饰符链：\n" + violations.joined(separator: "\n")
        )
    }

    // MARK: - 1.5. Social Media Suite Views Strict Guard

    /// 0.39.0 社交媒体全栈创作工坊（`Sources/Kown/Views/Social/*.swift`）严格栈深门禁：
    /// 全部新增社媒视图必须包含显式类型擦除边界，单段未擦除修饰符链 ≤ 10，连续弹窗修饰符 ≤ 2。
    func testSocialSuiteViewsEnforceShallowModifierChainsAndTypeErasure() throws {
        let socialRoot = Self.viewsRootURL.appendingPathComponent("Social", isDirectory: true)
        let socialFiles = try Self.allSwiftFiles(under: socialRoot)
        XCTAssertGreaterThanOrEqual(
            socialFiles.count,
            9,
            "Expected at least 9 SwiftUI view files under Sources/Kown/Views/Social, found \(socialFiles.count)"
        )

        var violations: [String] = []
        for fileURL in socialFiles {
            let relPath = Self.relativeViewPath(for: fileURL, root: Self.viewsRootURL)
            let source = try String(contentsOf: fileURL, encoding: .utf8)
            let report = SwiftUIModifierChainScanner.scan(source: source, relativePath: relPath)

            if !report.hasTypeErasureBoundary {
                violations.append("[\(relPath)] 缺少 kownEraseToAnyView() / AnyView 类型擦除边界")
            }
            if let longest = report.maxChain, longest.count > 10 {
                violations.append(
                    "[\(relPath):L\(longest.startLine)-L\(longest.endLine)] 未擦除修饰符链达 \(longest.count) 层（社媒视图上限 ≤ 10）：\(longest.summary)"
                )
            }
            if let deepestPresentation = report.maxPresentationChain,
               deepestPresentation.presentationModifiers.count > 2 {
                let mods = deepestPresentation.presentationModifiers.map { "\($0.name)@L\($0.line)" }.joined(separator: ", ")
                violations.append(
                    "[\(relPath):L\(deepestPresentation.startLine)-L\(deepestPresentation.endLine)] 连续堆叠 \(deepestPresentation.presentationModifiers.count) 个弹窗修饰符（上限 ≤ 2）：\(mods)"
                )
            }
        }

        XCTAssertTrue(
            violations.isEmpty,
            "社媒工坊视图栈深护栏检测到违规：\n" + violations.joined(separator: "\n")
        )
    }

    // MARK: - 2. Repository-Wide Views Stack-Depth Regression Guard

    /// 全仓 `Sources/Kown/Views/` 静态扫描护栏：
    /// PR #18 已完成首屏主壳层类型擦除加固，现全面收紧全仓上限：单段未擦除修饰符链 ≤ 12，连续弹窗修饰符 ≤ 4（零豁免）。
    func testAllViewsUnderSourcesKownViewsGuardAgainstStackOverflowRegressions() throws {
        let root = Self.viewsRootURL
        let swiftFiles = try Self.allSwiftFiles(under: root)
        XCTAssertGreaterThan(
            swiftFiles.count,
            80,
            "Expected to scan >80 SwiftUI view files under Sources/Kown/Views, found \(swiftFiles.count)"
        )

        let globalMaxChainLength = 12
        let globalMaxPresentationStack = 4

        var violations: [String] = []

        for fileURL in swiftFiles {
            let relPath = Self.relativeViewPath(for: fileURL, root: root)
            let source = try String(contentsOf: fileURL, encoding: .utf8)
            let report = SwiftUIModifierChainScanner.scan(source: source, relativePath: relPath)

            if let longest = report.maxChain, longest.count > globalMaxChainLength {
                violations.append(
                    "[\(relPath):L\(longest.startLine)-L\(longest.endLine)] 未擦除修饰符链达 \(longest.count) 层（全仓上限 ≤ \(globalMaxChainLength)），存在 iOS 1MB 主线程栈溢出风险：\(longest.summary)"
                )
            }

            if let deepestPresentation = report.maxPresentationChain,
               deepestPresentation.presentationModifiers.count > globalMaxPresentationStack {
                let mods = deepestPresentation.presentationModifiers.map { "\($0.name)@L\($0.line)" }.joined(separator: ", ")
                violations.append(
                    "[\(relPath):L\(deepestPresentation.startLine)-L\(deepestPresentation.endLine)] 连续堆叠 \(deepestPresentation.presentationModifiers.count) 个 .sheet/.alert/.fileImporter 等弹窗修饰符（上限 ≤ \(globalMaxPresentationStack)），请使用 kownEraseToAnyView() 分段截断：\(mods)"
                )
            }
        }

        XCTAssertTrue(
            violations.isEmpty,
            "SwiftUI 栈深回归扫描失败（Sources/Kown/Views）：\n" + violations.joined(separator: "\n")
        )
    }

    // MARK: - 2.5. App 入口 / Watch / Share / Widgets / Keyboard 扩展 target 护栏

    /// 扩展扫描目标与各自的精确上限。
    /// - `KownApp.swift`、`ios/Widgets`(含灵动岛 `DeepTaskLiveActivity`)在本次改动白名单内,已按需补类型擦除;
    /// - Watch / Share / Keyboard 当前链长都在安全范围内,上限按现状卡死,防止未来劣化。
    struct ExtendedScanTarget {
        let path: String
        let isDirectory: Bool
        let maxChainLength: Int
        let maxPresentationStack: Int
    }

    /// 上限按 0.39.1 实测值(KownApp 8、Watch 6、Share 0、Widgets 5、Keyboard 5)留 2 层余量卡死。
    static let extendedScanTargets: [ExtendedScanTarget] = [
        ExtendedScanTarget(path: "Sources/Kown/KownApp.swift", isDirectory: false, maxChainLength: 10, maxPresentationStack: 2),
        ExtendedScanTarget(path: "Sources/KownWatch", isDirectory: true, maxChainLength: 8, maxPresentationStack: 1),
        ExtendedScanTarget(path: "Sources/KownShare", isDirectory: true, maxChainLength: 4, maxPresentationStack: 1),
        ExtendedScanTarget(path: "ios/Widgets", isDirectory: true, maxChainLength: 8, maxPresentationStack: 1),
        ExtendedScanTarget(path: "ios/Keyboard", isDirectory: true, maxChainLength: 8, maxPresentationStack: 1)
    ]

    func testAppEntryAndExtensionTargetsGuardAgainstStackOverflowRegressions() throws {
        let root = Self.repoRootURL
        var violations: [String] = []
        var scannedFiles = 0
        var measurements: [String] = []

        for target in Self.extendedScanTargets {
            let targetURL = root.appendingPathComponent(target.path, isDirectory: target.isDirectory)
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: targetURL.path),
                "扩展栈深护栏目标不存在：\(target.path)"
            )
            let files = target.isDirectory ? try Self.allSwiftFiles(under: targetURL) : [targetURL]
            XCTAssertFalse(files.isEmpty, "扩展栈深护栏目标下没有 Swift 文件：\(target.path)")

            for fileURL in files {
                scannedFiles += 1
                let relPath = Self.relativeViewPath(for: fileURL, root: root)
                let source = try String(contentsOf: fileURL, encoding: .utf8)
                let report = SwiftUIModifierChainScanner.scan(source: source, relativePath: relPath)
                let longest = report.maxChain?.count ?? 0
                let presentation = report.maxPresentationChain?.presentationModifiers.count ?? 0
                measurements.append("\(relPath): chain=\(longest) presentation=\(presentation)")

                if let chain = report.maxChain, chain.count > target.maxChainLength {
                    violations.append(
                        "[\(relPath):L\(chain.startLine)-L\(chain.endLine)] 未擦除修饰符链达 \(chain.count) 层（\(target.path) 上限 ≤ \(target.maxChainLength)）：\(chain.summary)"
                    )
                }
                if let chain = report.maxPresentationChain,
                   chain.presentationModifiers.count > target.maxPresentationStack {
                    let mods = chain.presentationModifiers.map { "\($0.name)@L\($0.line)" }.joined(separator: ", ")
                    violations.append(
                        "[\(relPath):L\(chain.startLine)-L\(chain.endLine)] 连续堆叠 \(chain.presentationModifiers.count) 个弹窗修饰符（上限 ≤ \(target.maxPresentationStack)）：\(mods)"
                    )
                }
            }
        }

        XCTAssertGreaterThanOrEqual(scannedFiles, 15, "扩展栈深护栏扫描文件过少：\(scannedFiles)")
        XCTAssertTrue(
            violations.isEmpty,
            "App 入口 / 扩展 target 栈深回归扫描失败：\n" + violations.joined(separator: "\n")
                + "\n当前实测：\n" + measurements.joined(separator: "\n")
        )
    }

    func testTypeErasureDetectionIgnoresCommentedOutAnyView() {
        let commentedOnly = """
        struct FakeErasedView: View {
            // 以前这里用过 AnyView(content),现在删掉了
            /* .kownEraseToAnyView() 也只是注释 */
            var body: some View {
                Text("Hi").padding()
            }
        }
        """
        let fakeReport = SwiftUIModifierChainScanner.scan(source: commentedOnly, relativePath: "FakeErasedView.swift")
        XCTAssertFalse(fakeReport.hasTypeErasureBoundary, "注释里的 AnyView( 不能算作类型擦除边界")

        let realErasure = """
        struct RealErasedView: View {
            var body: some View {
                AnyView(Text("Hi").padding()) // 真正的擦除
            }
        }
        """
        let realReport = SwiftUIModifierChainScanner.scan(source: realErasure, relativePath: "RealErasedView.swift")
        XCTAssertTrue(realReport.hasTypeErasureBoundary)
    }

    // MARK: - 3. Scanner Unit Verification

    func testScannerDetectsUnErasedPresentationChainAndAcceptsSegmentedAnyViewChain() {
        let dangerousSource = """
        struct DangerousView: View {
            var body: some View {
                List { Text("Hello") }
                    .sheet(isPresented: $a) { EmptyView() }
                    .sheet(isPresented: $b) { EmptyView() }
                    .fileImporter(isPresented: $c, allowedContentTypes: [.pdf]) { _ in }
                    .fileImporter(isPresented: $d, allowedContentTypes: [.folder]) { _ in }
                    .fileImporter(isPresented: $e, allowedContentTypes: [.plainText]) { _ in }
                    .alert("Oops", isPresented: $f) { Button("OK") {} }
            }
        }
        """

        let dangerousReport = SwiftUIModifierChainScanner.scan(source: dangerousSource, relativePath: "DangerousView.swift")
        XCTAssertFalse(dangerousReport.hasTypeErasureBoundary)
        XCTAssertEqual(dangerousReport.maxChain?.count, 6)
        XCTAssertEqual(dangerousReport.maxPresentationChain?.presentationModifiers.count, 6)

        let hardenedSource = """
        struct HardenedView: View {
            var body: some View {
                let stage1 = eraseView(List { Text("Hello") })
                    .sheet(isPresented: $a) { EmptyView() }
                    .sheet(isPresented: $b) { EmptyView() }

                let stage2 = eraseView(stage1)
                    .fileImporter(isPresented: $c, allowedContentTypes: [.pdf]) { _ in }
                    .fileImporter(isPresented: $d, allowedContentTypes: [.folder]) { _ in }

                eraseView(stage2)
                    .fileImporter(isPresented: $e, allowedContentTypes: [.plainText]) { _ in }
                    .alert("Oops", isPresented: $f) { Button("OK") {} }
            }
        }
        """

        let hardenedReport = SwiftUIModifierChainScanner.scan(source: hardenedSource, relativePath: "HardenedView.swift")
        XCTAssertTrue(hardenedReport.hasTypeErasureBoundary)
        XCTAssertEqual(hardenedReport.maxChain?.count, 2)
        XCTAssertEqual(hardenedReport.maxPresentationChain?.presentationModifiers.count, 2)
    }

    func testScannerTracksChainsAcrossPlatformDirectivesAndResetsOnEraseToAnyView() {
        let source = """
        struct ConditionalView: View {
            var body: some View {
                Text("Hi")
                    .font(.caption)
                    #if os(iOS)
                    .padding(8)
                    .background(.thinMaterial)
                    #endif
                    .overlay { Capsule().stroke(.primary) }
                    .eraseToAnyView()
                    .sheet(isPresented: $s1) { EmptyView() }
                    .alert("Done", isPresented: $s2) { Button("OK") {} }
            }
        }
        """

        let report = SwiftUIModifierChainScanner.scan(source: source, relativePath: "ConditionalView.swift")
        XCTAssertTrue(report.hasTypeErasureBoundary)
        XCTAssertEqual(report.maxChain?.count, 4)
        XCTAssertEqual(report.maxPresentationChain?.presentationModifiers.count, 2)
    }
}
