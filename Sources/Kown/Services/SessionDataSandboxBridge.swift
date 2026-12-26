import Foundation

/// 会话级附件数据沙箱挂载桥接服务：
/// 1) 将会话挂载的 CSV / JSON / TSV / 文本附件安全物化到会话专属沙箱 `./inputs/` 目录；
/// 2) 严格执行文件名净化与路径穿越防护（拦截 `../`、绝对路径、URL 编码穿越、隐藏点文件、符号链接逃逸）；
/// 3) 自动生成 Python / JavaScript 读取引导头（零外部依赖 stdlib helper），打通
///    「上传表格附件 → 跑代码分析 → 产出交互图表 / 清洗后 CSV」全链路。
enum SessionDataSandboxBridge {

    static let defaultMaxFileBytes = 5 * 1024 * 1024 // 5MB
    static let defaultMaxReadBytes = 512 * 1024      // 512KB
    static let maxFilenameLength = 120

    enum DataFormat: String, Codable, Equatable, Hashable, Sendable {
        case csv
        case tsv
        case json
        case text

        static func detect(filename: String) -> DataFormat {
            let ext = (filename as NSString).pathExtension.lowercased()
            switch ext {
            case "csv":
                return .csv
            case "tsv":
                return .tsv
            case "json", "jsonl", "ndjson":
                return .json
            default:
                return .text
            }
        }
    }

    enum ScriptLanguage: String, Codable, Equatable, Hashable, Sendable {
        case python
        case javascript
    }

    enum BridgeError: LocalizedError, Equatable, Sendable {
        case invalidSessionID
        case pathTraversalBlocked(String)
        case fileTooLarge(name: String, byteCount: Int, limit: Int)
        case fileNotFound(String)
        case ioFailed(String)

        var errorDescription: String? {
            switch self {
            case .invalidSessionID:
                return "无效的会话标识"
            case .pathTraversalBlocked(let raw):
                return "安全拦截：禁止路径穿越或非法路径「\(raw)」"
            case .fileTooLarge(let name, let byteCount, let limit):
                return "附件「\(name)」超过沙箱单文件上限（\(byteCount) > \(limit) 字节）"
            case .fileNotFound(let name):
                return "沙箱输入目录中未找到文件「\(name)」"
            case .ioFailed(let detail):
                return "沙箱读写失败：\(detail)"
            }
        }
    }

    /// 可物化到会话沙箱的轻量输入文件描述（可从 `Attachment` 转换，也可直接构造）。
    struct SandboxInputFile: Identifiable, Codable, Equatable, Hashable, Sendable {
        let id: UUID
        let name: String
        let content: String

        init(id: UUID = UUID(), name: String, content: String) {
            self.id = id
            self.name = name
            self.content = content
        }
    }

    /// 单个已安全物化到 `<sessionRoot>/inputs/` 的文件元数据。
    struct MountedInput: Identifiable, Codable, Equatable, Hashable, Sendable {
        let id: UUID
        let originalName: String
        let sanitizedName: String
        /// 始终固定为 `./inputs/<sanitizedName>`，供脚本相对路径读取。
        let relativePath: String
        let fileURL: URL
        let format: DataFormat
        let byteCount: Int
        /// 若为 CSV/TSV，预解析出的表头列名，供引导头与模型提示使用。
        let previewColumns: [String]
        let rowCount: Int?
    }

    /// 一次会话沙箱物化清单。
    struct SessionMountManifest: Codable, Equatable, Sendable {
        let sessionID: String
        let sanitizedSessionID: String
        let workspaceURL: URL
        let inputsDirectoryURL: URL
        let mountedFiles: [MountedInput]
        let skippedAttachments: [String]
        let createdAt: Date

        var isEmpty: Bool { mountedFiles.isEmpty }
    }

    /// 通过沙箱桥接执行分析脚本后的全链路产出：包含原始运行结果 + 自动提取的交互图表与清洗后 CSV。
    struct SessionAnalysisResult: Sendable {
        let runResult: CodeRunResult
        let charts: [InteractiveChartSpec]
        let tables: [InteractiveCSVTableModel]
    }

    // MARK: - 根目录与路径安全净化（防路径穿越）

    static var defaultBaseDirectory: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-session-sandboxes", isDirectory: true)
    }

    /// 净化 sessionID：仅保留 ASCII 字母、数字、`-`、`_`，防止通过 sessionID 注入目录穿越。
    static func sanitizeSessionID(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = trimmed.unicodeScalars.filter { scalar in
            (scalar.value >= 48 && scalar.value <= 57)   // 0-9
            || (scalar.value >= 65 && scalar.value <= 90) // A-Z
            || (scalar.value >= 97 && scalar.value <= 122) // a-z
            || scalar == "-" || scalar == "_"
        }
        let result = String(String.UnicodeScalarView(allowed)).prefix(64)
        return result.isEmpty ? "default-session" : String(result)
    }

    /// 将任意用户附件名净化为绝对安全的单层文件名（彻底杜绝 `../`、`..\`、绝对路径、URL 编码穿越、空字节、隐藏点文件）。
    static func sanitizeFilename(_ raw: String, fallbackIndex: Int = 1) -> String {
        // 先做一轮 URL 解码检测，避免 `%2e%2e%2f` 伪装成普通文件名后在下游被解码
        var working = raw.removingPercentEncoding ?? raw
        // 移除空字节与控制字符
        working = String(working.unicodeScalars.filter { scalar in
            scalar.value >= 0x20 && scalar.value != 0x7F
        })
        // 统一反斜杠为正斜杠并只取最后一段有效 basename（忽略 `.` / `..` / 空段）
        let normalizedSeparators = working.replacingOccurrences(of: "\\", with: "/")
        let segments = normalizedSeparators
            .split(separator: "/", omittingEmptySubsequences: true)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." }

        var candidate = segments.last ?? ""
        // 去掉任何残留 `..` 序列、盘符冒号与危险字符
        candidate = candidate
            .replacingOccurrences(of: "..", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // 剥离开头所有点（禁止创建 `.env` / `.bashrc` 等隐藏文件）
        while candidate.hasPrefix(".") {
            candidate.removeFirst()
        }

        // 把除常见安全字符（字母/数字/中文/点/连字符/下划线/空格）外的字符替换为下划线
        let safeChars = candidate.map { ch -> Character in
            if ch.isLetter || ch.isNumber || ch == "." || ch == "-" || ch == "_" || ch == " " {
                return ch
            }
            return "_"
        }
        candidate = String(safeChars).trimmingCharacters(in: .whitespacesAndNewlines)
        // 避免末尾点或全符号
        while candidate.hasSuffix(".") {
            candidate.removeLast()
        }

        if candidate.isEmpty {
            return "input_\(fallbackIndex).txt"
        }

        // 长度封顶同时保留扩展名
        if candidate.count > maxFilenameLength {
            let ext = (candidate as NSString).pathExtension
            let stem = (candidate as NSString).deletingPathExtension
            if !ext.isEmpty && ext.count <= 16 {
                let keep = max(1, maxFilenameLength - ext.count - 1)
                candidate = String(stem.prefix(keep)) + "." + ext
            } else {
                candidate = String(candidate.prefix(maxFilenameLength))
            }
        }
        return candidate
    }

    /// 严格校验用户请求的相对文件名是否尝试越狱；通过则返回位于 `inputsDir` 内的真实安全 URL。
    static func resolveSafeInputURL(filename: String, in inputsDir: URL) throws -> URL {
        let trimmed = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw BridgeError.pathTraversalBlocked(filename)
        }
        let decoded = trimmed.removingPercentEncoding ?? trimmed
        // 显式拒绝包含目录分隔符、父目录引用、空字节、盘符冒号或绝对路径前缀的请求
        if trimmed.contains("/") || trimmed.contains("\\") || trimmed.contains("..") || trimmed.contains("\0")
            || decoded.contains("/") || decoded.contains("\\") || decoded.contains("..") || decoded.contains("\0")
            || trimmed.hasPrefix(".") || trimmed.contains(":") {
            throw BridgeError.pathTraversalBlocked(filename)
        }

        let canonicalInputs = inputsDir.resolvingSymlinksInPath().standardizedFileURL
        let candidate = canonicalInputs.appendingPathComponent(trimmed, isDirectory: false).standardizedFileURL
        let basePrefix = canonicalInputs.path.hasSuffix("/") ? canonicalInputs.path : canonicalInputs.path + "/"
        guard candidate.path.hasPrefix(basePrefix) else {
            throw BridgeError.pathTraversalBlocked(filename)
        }
        // 如果文件已存在，再校验真实符号链接目标不能跳出 inputsDir
        if FileManager.default.fileExists(atPath: candidate.path) {
            let resolved = candidate.resolvingSymlinksInPath().standardizedFileURL
            guard resolved.path.hasPrefix(basePrefix) else {
                throw BridgeError.pathTraversalBlocked(filename)
            }
        }
        return candidate
    }

    /// 获取某会话的专属沙箱目录与 `./inputs/` 目录（不自动建目录）。
    static func sessionDirectories(
        sessionID: String,
        baseDirectory: URL? = nil
    ) -> (workspaceURL: URL, inputsDirectoryURL: URL) {
        let safeSession = sanitizeSessionID(sessionID)
        let root = (baseDirectory ?? defaultBaseDirectory)
            .appendingPathComponent(safeSession, isDirectory: true)
        let inputs = root.appendingPathComponent("inputs", isDirectory: true)
        return (root, inputs)
    }

    // MARK: - 一键物化附件到 `./inputs/`

    /// 从会话的 `[Attachment]` 筛选 CSV / JSON / TSV / 文本（以及可选 PDF 抽出文本）并物化到会话专属 `./inputs/`。
    @discardableResult
    static func materialize(
        attachments: [Attachment],
        sessionID: String,
        includePDFText: Bool = true,
        baseDirectory: URL? = nil,
        maxFileBytes: Int = defaultMaxFileBytes
    ) throws -> SessionMountManifest {
        var inputs: [SandboxInputFile] = []
        var skipped: [String] = []

        for att in attachments {
            switch att {
            case .file(let payload):
                inputs.append(SandboxInputFile(id: payload.id, name: payload.name, content: payload.content))
            case .pdf(let pdf):
                if includePDFText && !pdf.extractedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let base = (pdf.name as NSString).deletingPathExtension
                    let txtName = (base.isEmpty ? "document" : base) + ".txt"
                    inputs.append(SandboxInputFile(id: pdf.id, name: txtName, content: pdf.extractedText))
                } else {
                    skipped.append(pdf.name)
                }
            case .image(let img):
                skipped.append(img.name)
            }
        }

        let manifest = try materialize(
            files: inputs,
            sessionID: sessionID,
            baseDirectory: baseDirectory,
            maxFileBytes: maxFileBytes
        )
        return SessionMountManifest(
            sessionID: manifest.sessionID,
            sanitizedSessionID: manifest.sanitizedSessionID,
            workspaceURL: manifest.workspaceURL,
            inputsDirectoryURL: manifest.inputsDirectoryURL,
            mountedFiles: manifest.mountedFiles,
            skippedAttachments: manifest.skippedAttachments + skipped,
            createdAt: manifest.createdAt
        )
    }

    /// 将一组 `SandboxInputFile` 物化到会话专属 `./inputs/` 目录，自动去重文件名并严格防护路径穿越。
    @discardableResult
    static func materialize(
        files: [SandboxInputFile],
        sessionID: String,
        baseDirectory: URL? = nil,
        maxFileBytes: Int = defaultMaxFileBytes
    ) throws -> SessionMountManifest {
        let trimmedSession = sessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSession.isEmpty else {
            throw BridgeError.invalidSessionID
        }

        let safeSession = sanitizeSessionID(trimmedSession)
        let dirs = sessionDirectories(sessionID: safeSession, baseDirectory: baseDirectory)
        let fm = FileManager.default
        do {
            try fm.createDirectory(
                at: dirs.inputsDirectoryURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700 as NSNumber]
            )
        } catch {
            throw BridgeError.ioFailed(error.localizedDescription)
        }

        var usedNames: Set<String> = []
        var mounted: [MountedInput] = []
        var skipped: [String] = []

        for (index, file) in files.enumerated() {
            let data = Data(file.content.utf8)
            if data.count > maxFileBytes {
                skipped.append(file.name)
                continue
            }

            let baseSafeName = sanitizeFilename(file.name, fallbackIndex: index + 1)
            let uniqueName = deduplicateFilename(baseSafeName, used: &usedNames)
            let targetURL = try resolveSafeInputURL(filename: uniqueName, in: dirs.inputsDirectoryURL)

            do {
                try data.write(to: targetURL, options: .atomic)
            } catch {
                throw BridgeError.ioFailed(error.localizedDescription)
            }

            let format = DataFormat.detect(filename: uniqueName)
            var previewColumns: [String] = []
            var rowCount: Int?
            if format == .csv || format == .tsv {
                let forcedDelim: Character? = format == .tsv ? "\t" : nil
                if let table = InteractiveCSVTableModel.parse(file.content, forcedDelimiter: forcedDelim) {
                    previewColumns = table.headers
                    rowCount = table.rowCount
                }
            }

            mounted.append(MountedInput(
                id: file.id,
                originalName: file.name,
                sanitizedName: uniqueName,
                relativePath: "./inputs/\(uniqueName)",
                fileURL: targetURL,
                format: format,
                byteCount: data.count,
                previewColumns: previewColumns,
                rowCount: rowCount
            ))
        }

        return SessionMountManifest(
            sessionID: trimmedSession,
            sanitizedSessionID: safeSession,
            workspaceURL: dirs.workspaceURL,
            inputsDirectoryURL: dirs.inputsDirectoryURL,
            mountedFiles: mounted,
            skippedAttachments: skipped,
            createdAt: Date()
        )
    }

    /// 安全读取某会话 `./inputs/` 中已挂载的指定文件（严格拦截路径穿越与超大读取）。
    static func readMountedFile(
        named filename: String,
        sessionID: String,
        baseDirectory: URL? = nil,
        maxBytes: Int = defaultMaxReadBytes
    ) throws -> String {
        let dirs = sessionDirectories(sessionID: sessionID, baseDirectory: baseDirectory)
        let targetURL = try resolveSafeInputURL(filename: filename, in: dirs.inputsDirectoryURL)
        guard FileManager.default.fileExists(atPath: targetURL.path) else {
            throw BridgeError.fileNotFound(filename)
        }
        guard let fh = try? FileHandle(forReadingFrom: targetURL) else {
            throw BridgeError.ioFailed("无法打开文件 \(filename)")
        }
        defer { try? fh.close() }
        let data = (try? fh.read(upToCount: maxBytes)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// 清理会话专属沙箱目录（删除整个会话临时工作区）。
    static func cleanupSession(sessionID: String, baseDirectory: URL? = nil) {
        let dirs = sessionDirectories(sessionID: sessionID, baseDirectory: baseDirectory)
        try? FileManager.default.removeItem(at: dirs.workspaceURL)
    }

    // MARK: - Python / JavaScript 读取引导头生成

    /// 为指定会话清单生成可直接注入到执行脚本顶部的 Python 或 JavaScript 引导头。
    /// - `bindAbsoluteInputsDir`: 为 `true` 时将 `./inputs` 映射指向会话物化目录（适配每次新建临时目录的 `CodeSandboxService.run`）；
    ///   为 `false` 时默认相对当前目录的 `./inputs`。
    static func generatePrelude(
        for manifest: SessionMountManifest,
        language: ScriptLanguage,
        bindAbsoluteInputsDir: Bool = false
    ) -> String {
        switch language {
        case .python:
            return generatePythonPrelude(for: manifest, bindAbsoluteInputsDir: bindAbsoluteInputsDir)
        case .javascript:
            return generateJavaScriptPrelude(for: manifest, bindAbsoluteInputsDir: bindAbsoluteInputsDir)
        }
    }

    /// 将引导头与用户/模型分析代码拼接为完整可执行脚本。
    static func wrapScript(
        code: String,
        language: ScriptLanguage,
        manifest: SessionMountManifest,
        bindAbsoluteInputsDir: Bool = true
    ) -> String {
        let prelude = generatePrelude(
            for: manifest,
            language: language,
            bindAbsoluteInputsDir: bindAbsoluteInputsDir
        )
        let commentHeader = language == .python
            ? "# --- User / Model Analysis Script ---"
            : "// --- User / Model Analysis Script ---"
        return prelude + "\n\n\(commentHeader)\n" + code
            .replacingOccurrences(of: "\r\n", with: "\n")
    }

    /// 为模型生成会话数据沙箱上下文提示（告知 `./inputs/` 中已挂载文件与列名，引导输出 ```chart / ```csv）。
    static func buildLLMContextPrompt(for manifest: SessionMountManifest) -> String {
        guard !manifest.mountedFiles.isEmpty else { return "" }
        var lines: [String] = []
        lines.append("【会话数据沙箱已挂载（./inputs/）】")
        for item in manifest.mountedFiles {
            var meta = "\(item.relativePath) (\(item.format.rawValue.uppercased()), \(item.byteCount) B"
            if let rows = item.rowCount {
                meta += ", \(rows) 行"
            }
            if !item.previewColumns.isEmpty {
                meta += ", 列: \(item.previewColumns.prefix(8).joined(separator: ", "))"
            }
            meta += ")"
            lines.append("- \(meta)")
        }
        lines.append("可在 Python 中调用 `kown_load_csv(name)` / `kown_load_json(name)` 或直接读取 `./inputs/<文件名>`；")
        lines.append("分析完成后可将清洗后的数据保存为 `.csv`，或输出 ```chart / ```csv 代码块用于原生交互画布渲染。")
        return lines.joined(separator: "\n")
    }

    /// 打通全链路：将挂载清单注入引导头 → 调用 `CodeSandboxService.run` 执行 → 自动提取产出的图表与 CSV 表格。
    static func runAnalysis(
        code: String,
        language: ScriptLanguage,
        manifest: SessionMountManifest
    ) async -> SessionAnalysisResult {
        let wrapped = wrapScript(
            code: code,
            language: language,
            manifest: manifest,
            bindAbsoluteInputsDir: true
        )
        let runResult = await CodeSandboxService.run(language: language.rawValue, code: wrapped)

        var charts: [InteractiveChartSpec] = []
        var tables: [InteractiveCSVTableModel] = []

        // 1. 从沙箱工作目录产物文件（.json / .csv / .tsv）解析
        for artifact in runResult.artifacts {
            guard let text = artifact.previewText, !text.isEmpty else { continue }
            switch artifact.kind {
            case .chartJSON:
                if let spec = InteractiveChartSpec.parse(text) {
                    charts.append(spec)
                }
            case .csv:
                let forced: Character? = artifact.filename.lowercased().hasSuffix(".tsv") ? "\t" : nil
                if let table = InteractiveCSVTableModel.parse(text, title: artifact.filename, forcedDelimiter: forced) {
                    tables.append(table)
                }
            case .text:
                if artifact.filename.lowercased().hasSuffix(".json"),
                   let spec = InteractiveChartSpec.parse(text) {
                    charts.append(spec)
                }
            default:
                break
            }
        }

        // 2. 从 stdout 中提取模型/脚本打印的 ```chart / ```echarts / ```csv 围栏块
        let extracted = ArtifactExtractor.extractDataArtifacts(runResult.stdout)
        for item in extracted {
            if let spec = item.chartSpec {
                charts.append(spec)
            }
            if let table = item.csvTable {
                tables.append(table)
            }
        }

        return SessionAnalysisResult(runResult: runResult, charts: charts, tables: tables)
    }

    // MARK: - 引导头模板实现

    private static func generatePythonPrelude(
        for manifest: SessionMountManifest,
        bindAbsoluteInputsDir: Bool
    ) -> String {
        let inputsDirExpr = bindAbsoluteInputsDir
            ? jsonStringLiteral(manifest.inputsDirectoryURL.path)
            : "\"./inputs\""
        let fileMapEntries = manifest.mountedFiles.map { item -> String in
            let k = jsonStringLiteral(item.sanitizedName)
            let v = jsonStringLiteral(item.relativePath)
            return "    \(k): \(v),"
        }.joined(separator: "\n")

        let fileSummaryComments = manifest.mountedFiles.map { item -> String in
            let cols = item.previewColumns.isEmpty ? "" : " cols=\(item.previewColumns.prefix(6).joined(separator: ","))"
            return "# - \(item.relativePath) [\(item.format.rawValue)]\(cols)"
        }.joined(separator: "\n")

        let symlinkSnippet: String
        if bindAbsoluteInputsDir {
            symlinkSnippet = """
            if not os.path.exists("./inputs") and os.path.isdir(_KOWN_REAL_INPUTS_DIR):
                try:
                    os.symlink(_KOWN_REAL_INPUTS_DIR, "./inputs")
                except OSError:
                    pass
            """
        } else {
            symlinkSnippet = ""
        }

        return """
        # Kown Session Data Sandbox Prelude (Python)
        # Session: \(manifest.sanitizedSessionID)
        \(fileSummaryComments.isEmpty ? "# (no mounted inputs)" : fileSummaryComments)
        import csv as _kown_csv
        import json as _kown_json
        import os

        _KOWN_REAL_INPUTS_DIR = \(inputsDirExpr)
        KOWN_INPUTS_DIR = "./inputs" if os.path.exists("./inputs") else _KOWN_REAL_INPUTS_DIR
        \(symlinkSnippet)
        KOWN_INPUTS = {
        \(fileMapEntries)
        }

        def kown_input_path(name):
            base = os.path.basename(str(name))
            return os.path.join(_KOWN_REAL_INPUTS_DIR, base)

        def kown_load_text(name, encoding="utf-8-sig"):
            with open(kown_input_path(name), "r", encoding=encoding) as _f:
                return _f.read()

        def kown_load_json(name):
            return _kown_json.loads(kown_load_text(name))

        def kown_load_csv(name, delimiter=None):
            path = kown_input_path(name)
            if delimiter is None:
                delimiter = "\\t" if path.lower().endswith(".tsv") else ","
            with open(path, "r", encoding="utf-8-sig", newline="") as _f:
                return list(_kown_csv.DictReader(_f, delimiter=delimiter))

        def kown_emit_chart(spec, filename="chart.json"):
            with open(filename, "w", encoding="utf-8") as _f:
                _kown_json.dump(spec, _f, ensure_ascii=False, indent=2)
            print("```chart\\n" + _kown_json.dumps(spec, ensure_ascii=False) + "\\n```")

        def kown_save_csv(filename, headers, rows):
            with open(filename, "w", encoding="utf-8-sig", newline="") as _f:
                _w = _kown_csv.writer(_f)
                _w.writerow(headers)
                _w.writerows(rows)
        """
    }

    private static func generateJavaScriptPrelude(
        for manifest: SessionMountManifest,
        bindAbsoluteInputsDir: Bool
    ) -> String {
        let inputsDirExpr = bindAbsoluteInputsDir
            ? jsonStringLiteral(manifest.inputsDirectoryURL.path)
            : "\"./inputs\""
        let fileMapEntries = manifest.mountedFiles.map { item -> String in
            let k = jsonStringLiteral(item.sanitizedName)
            let v = jsonStringLiteral(item.relativePath)
            return "  \(k): \(v),"
        }.joined(separator: "\n")

        let fileSummaryComments = manifest.mountedFiles.map { item -> String in
            let cols = item.previewColumns.isEmpty ? "" : " cols=\(item.previewColumns.prefix(6).joined(separator: ","))"
            return "// - \(item.relativePath) [\(item.format.rawValue)]\(cols)"
        }.joined(separator: "\n")

        return """
        // Kown Session Data Sandbox Prelude (JavaScript)
        // Session: \(manifest.sanitizedSessionID)
        \(fileSummaryComments.isEmpty ? "// (no mounted inputs)" : fileSummaryComments)
        const _kownFS = (typeof require === "function") ? require("fs") : null;
        const _kownPath = (typeof require === "function") ? require("path") : null;
        const _KOWN_REAL_INPUTS_DIR = \(inputsDirExpr);
        const KOWN_INPUTS_DIR = "./inputs";
        const KOWN_INPUTS = {
        \(fileMapEntries)
        };
        if (_kownFS && !_kownFS.existsSync("./inputs") && _kownFS.existsSync(_KOWN_REAL_INPUTS_DIR)) {
          try { _kownFS.symlinkSync(_KOWN_REAL_INPUTS_DIR, "./inputs"); } catch (_) {}
        }
        function kownInputPath(name) {
          const base = _kownPath ? _kownPath.basename(String(name)) : String(name).split(/[\\\\/]/).pop();
          return _kownPath ? _kownPath.join(_KOWN_REAL_INPUTS_DIR, base) : (_KOWN_REAL_INPUTS_DIR + "/" + base);
        }
        function kownLoadText(name) {
          if (!_kownFS) throw new Error("当前 JS 运行时不支持文件系统读取");
          return _kownFS.readFileSync(kownInputPath(name), "utf8").replace(/^\\uFEFF/, "");
        }
        function kownLoadJSON(name) {
          return JSON.parse(kownLoadText(name));
        }
        function kownEmitChart(spec, filename = "chart.json") {
          const text = JSON.stringify(spec, null, 2);
          if (_kownFS) { _kownFS.writeFileSync(filename, text, "utf8"); }
          console.log("```chart\\n" + JSON.stringify(spec) + "\\n```");
        }
        """
    }

    private static func deduplicateFilename(_ candidate: String, used: inout Set<String>) -> String {
        let lowerKey = candidate.lowercased()
        if used.insert(lowerKey).inserted {
            return candidate
        }
        let ext = (candidate as NSString).pathExtension
        let stem = (candidate as NSString).deletingPathExtension
        var suffix = 2
        while true {
            let next = ext.isEmpty ? "\(stem)_\(suffix)" : "\(stem)_\(suffix).\(ext)"
            if used.insert(next.lowercased()).inserted {
                return next
            }
            suffix += 1
        }
    }

    private static func jsonStringLiteral(_ s: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [s], options: [.fragmentsAllowed, .withoutEscapingSlashes]),
           let arr = String(data: data, encoding: .utf8) {
            return String(arr.dropFirst().dropLast())
        }
        return "\"\""
    }
}
