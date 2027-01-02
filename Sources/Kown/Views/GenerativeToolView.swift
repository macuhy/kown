import SwiftUI
import WebKit

// MARK: - 外链导航安全锁策略（纯逻辑、跨平台可单测）

/// 生成式交互工具 WebView 的外链导航安全锁：
/// - 仅放行初始离线文档加载（`about:blank` / 空 URL）与同页 `#anchor` 锚点跳转；
/// - 严格拦截一切外部 URL（`http` / `https` / `file` / `ftp` / `ws` / `mailto` / `tel` / `javascript` / 自定义 Scheme）
///   与新窗口弹窗，杜绝生成式 HTML 诱导外跳、数据外泄或本地文件探测。
enum GenerativeToolNavigationGuard {
    enum Decision: Equatable, Sendable {
        case allow
        case block(reason: String, blockedURL: String)

        var isAllowed: Bool {
            if case .allow = self { return true }
            return false
        }
    }

    /// 评估一次 WebView 导航请求的安全性。
    /// - Parameters:
    ///   - url: 目标 URL（`loadHTMLString(..., baseURL: nil)` 的初始导航通常为 `about:blank` 或 `nil`）。
    ///   - isInitialLoad: 是否处于首次文档加载阶段。
    ///   - isMainFrame: 是否为主框架导航（子 iframe 外部跳转一律拒绝）。
    static func evaluate(
        url: URL?,
        isInitialLoad: Bool,
        isMainFrame: Bool = true
    ) -> Decision {
        let raw = url?.absoluteString ?? ""
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        // 空 URL 仅在初始主框架 loadHTMLString 时放行
        if trimmed.isEmpty {
            return (isInitialLoad && isMainFrame)
                ? .allow
                : .block(reason: "拦截非初始空导航", blockedURL: "about:blank")
        }

        let lower = trimmed.lowercased()

        // 放行同文档 `about:blank`（初始加载）与页内锚点 `about:blank#section`（兼容旧版 Foundation 将 `#` 编码为 `%23`）
        if lower == "about:blank" {
            return (isInitialLoad && isMainFrame)
                ? .allow
                : .block(reason: "拦截重复文档导航", blockedURL: trimmed)
        }
        if lower.hasPrefix("about:blank#")
            || lower.hasPrefix("about:blank%23")
            || trimmed.hasPrefix("#") {
            return isMainFrame
                ? .allow
                : .block(reason: "拦截子框架锚点跳转", blockedURL: trimmed)
        }
        // 有的系统会把锚点收成 about + blank + fragment，absoluteString 里不一定还留着 #。
        // 这种同页跳转仍然放行；带 fragment 的外部网址继续往下拦。
        if url?.scheme?.lowercased() == "about",
           let fragment = url?.fragment, !fragment.isEmpty {
            let path = (url?.path ?? "").lowercased()
            if path == "blank" || path == "/blank" || lower.hasPrefix("about:blank") {
                return isMainFrame
                    ? .allow
                    : .block(reason: "拦截子框架锚点跳转", blockedURL: trimmed)
            }
        }

        let scheme = url?.scheme?.lowercased() ?? ""
        switch scheme {
        case "http", "https":
            return .block(reason: "安全锁已拦截外部网页跳转", blockedURL: trimmed)
        case "file":
            return .block(reason: "安全锁已拦截本地文件访问", blockedURL: trimmed)
        case "javascript":
            return .block(reason: "安全锁已拦截 javascript: 伪协议导航", blockedURL: trimmed)
        case "data", "blob":
            return .block(reason: "安全锁已拦截非受控数据协议跳转", blockedURL: trimmed)
        default:
            return .block(reason: "安全锁已拦截外部协议导航（\(scheme.isEmpty ? "unknown" : scheme)）", blockedURL: trimmed)
        }
    }
}

// MARK: - 内置数据沙箱桥接处理器（window.kown.sandbox.*）

/// 处理生成式工具 WebView 通过 `window.kown.sandbox.*` 发出的内置数据沙箱桥接请求：
/// - `__kown_sandbox_list`: 列出当前会话已物化到 `./inputs/` 的全部数据文件元数据；
/// - `__kown_sandbox_read`: 安全读取指定输入文件文本（严格走 `SessionDataSandboxBridge.resolveSafeInputURL` 防路径穿越）；
/// - `__kown_sandbox_run`: 在已挂载的 `./inputs/` 上下文中执行 Python/JS 分析代码并返回 stdout 与图表/CSV 产物。
enum GenerativeToolSandboxBridgeHandler {
    static let listCallback = "__kown_sandbox_list"
    static let readCallback = "__kown_sandbox_read"
    static let runCallback = "__kown_sandbox_run"

    static func isSandboxCallback(_ name: String) -> Bool {
        name == listCallback || name == readCallback || name == runCallback
    }

    static func handle(
        request: GenerativeToolRequest,
        manifest: SessionDataSandboxBridge.SessionMountManifest?,
        codeExecEnabled: Bool,
        baseDirectory: URL? = nil
    ) async -> GenerativeToolResult {
        switch request.callback {
        case listCallback:
            guard let manifest else {
                return .success(requestID: request.requestID, value: [
                    "mounted": false,
                    "inputsDir": "./inputs",
                    "files": []
                ])
            }
            let filesPayload: [[String: Any]] = manifest.mountedFiles.map { item in
                [
                    "name": item.sanitizedName,
                    "originalName": item.originalName,
                    "relativePath": item.relativePath,
                    "format": item.format.rawValue,
                    "byteCount": item.byteCount,
                    "columns": item.previewColumns,
                    "rowCount": item.rowCount as Any
                ]
            }
            return .success(requestID: request.requestID, value: [
                "mounted": true,
                "sessionId": manifest.sanitizedSessionID,
                "inputsDir": "./inputs",
                "files": filesPayload
            ])

        case readCallback:
            guard let manifest else {
                return .failure(requestID: request.requestID, error: "当前会话尚未挂载数据沙箱")
            }
            let args = request.args
            let name = (args["name"] as? String) ?? (args["filename"] as? String) ?? ""
            do {
                let effectiveBase = baseDirectory ?? manifest.workspaceURL.deletingLastPathComponent()
                let content = try SessionDataSandboxBridge.readMountedFile(
                    named: name,
                    sessionID: manifest.sanitizedSessionID,
                    baseDirectory: effectiveBase
                )
                return .success(requestID: request.requestID, value: [
                    "name": name,
                    "content": content
                ])
            } catch {
                return .failure(requestID: request.requestID, error: error.localizedDescription)
            }

        case runCallback:
            guard codeExecEnabled else {
                return .failure(requestID: request.requestID, error: "本机代码执行未开启，请在「设置 ▸ 设备工具 ▸ 代码执行」中启用")
            }
            guard let manifest else {
                return .failure(requestID: request.requestID, error: "当前会话尚未挂载数据沙箱")
            }
            let args = request.args
            let code = (args["code"] as? String) ?? ""
            guard !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return .failure(requestID: request.requestID, error: "缺少待执行分析代码")
            }
            let langRaw = ((args["language"] as? String) ?? "python").lowercased()
            let lang: SessionDataSandboxBridge.ScriptLanguage = (langRaw == "javascript" || langRaw == "js") ? .javascript : .python
            let analysis = await SessionDataSandboxBridge.runAnalysis(
                code: code,
                language: lang,
                manifest: manifest
            )
            if let failure = analysis.runResult.failureReason {
                return .failure(requestID: request.requestID, error: failure)
            }
            return .success(requestID: request.requestID, value: [
                "stdout": analysis.runResult.stdout,
                "stderr": analysis.runResult.stderr,
                "exitCode": Int(analysis.runResult.exitCode),
                "timedOut": analysis.runResult.timedOut,
                "chartCount": analysis.charts.count,
                "tableCount": analysis.tables.count
            ])

        default:
            return .failure(requestID: request.requestID, error: "未知沙箱桥接调用：\(request.callback)")
        }
    }
}

// MARK: - 桥接 JS(在 document start 注入,确保工具内联脚本运行前 window.kown 与 window.kown.sandbox 已就绪)

/// 注入到每个工具 WebView 的桥接脚本。提供:
/// - `window.kown.call(name, args)` → 返回 Promise;把 {requestId, callback, args} postMessage 给宿主,
///   宿主处理后调 `window.kownResolve(requestId, payloadJSON)` 兑现 Promise。
/// - `window.kown.sandbox.listInputs()` / `readInput(name)` / `runAnalysis(language, code)` → 会话级数据沙箱桥接。
/// - 覆盖 `window.open` 防止弹窗越狱。
private let kownBridgeJS = """
(function () {
  if (window.kown && window.kown.__installed) return;
  var pending = {};
  var seq = 0;
  function uid() { seq += 1; return 'k' + Date.now() + '_' + seq; }
  function invoke(name, args) {
    return new Promise(function (resolve, reject) {
      var id = uid();
      pending[id] = { resolve: resolve, reject: reject };
      try {
        window.webkit.messageHandlers.kown.postMessage({
          requestId: id, callback: String(name), args: args || {}
        });
      } catch (e) {
        delete pending[id];
        reject(new Error('宿主桥不可用:' + e));
      }
    });
  }
  window.kown = {
    __installed: true,
    call: invoke,
    sandbox: {
      listInputs: function () { return invoke('__kown_sandbox_list', {}); },
      readInput: function (name) { return invoke('__kown_sandbox_read', { name: String(name || '') }); },
      runAnalysis: function (language, code) {
        return invoke('__kown_sandbox_run', { language: String(language || 'python'), code: String(code || '') });
      }
    }
  };
  // 安全锁：禁用 window.open 弹窗外跳
  try {
    window.open = function () { return null; };
  } catch (_) {}
  // 运行时 JS 错误捕获：回传宿主供一键 AI 自愈修复
  function reportRuntimeError(msg, source, line, col) {
    var text = String(msg || '').trim();
    if (!text) return;
    try {
      window.webkit.messageHandlers.kown.postMessage({
        kind: 'runtimeError',
        message: text.slice(0, 600),
        source: String(source || 'runtime'),
        line: Number(line || 0),
        column: Number(col || 0)
      });
    } catch (_) {}
  }
  window.addEventListener('error', function (event) {
    var msg = (event && (event.message || (event.error && event.error.message))) || 'Script error';
    reportRuntimeError(msg, 'window.onerror', event && event.lineno, event && event.colno);
  });
  window.addEventListener('unhandledrejection', function (event) {
    var reason = event ? event.reason : '';
    var msg = (reason && reason.message) ? reason.message : String(reason || 'Unhandled Promise rejection');
    reportRuntimeError(msg, 'unhandledrejection', 0, 0);
  });
  // 宿主回填:payload 是 {ok, value?, error?}。
  window.kownResolve = function (requestId, payload) {
    var p = pending[requestId];
    if (!p) return;
    delete pending[requestId];
    try {
      if (payload && payload.ok) { p.resolve(payload.value); }
      else { p.reject(new Error((payload && payload.error) || '回调失败')); }
    } catch (e) { p.reject(e); }
  };
})();
"""

// MARK: - 跨平台 WKWebView 封装(带回调桥 + 外链导航安全锁)

#if os(macOS)
struct GenerativeToolWebView: NSViewRepresentable {
    let html: String
    /// 处理 JS 回调:由 ViewModel / 数据沙箱桥注入。返回结果后 Coordinator 负责 evaluateJavaScript 回填。
    let onCallback: (GenerativeToolRequest) async -> GenerativeToolResult
    /// 外链导航被安全锁拦截时的可选通知回调（供面板展示安全提示条）。
    var onBlockedNavigation: ((String, String) -> Void)? = nil
    /// 运行时 JS 报错通知回调（供面板展示一键 AI 自愈修复横幅）。
    var onRuntimeError: ((ArtifactRuntimeError?) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onCallback: onCallback,
            onBlockedNavigation: onBlockedNavigation,
            onRuntimeError: onRuntimeError
        )
    }

    func makeNSView(context: Context) -> WKWebView {
        let web = makeConfiguredWebView(coordinator: context.coordinator)
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) {
        context.coordinator.onCallback = onCallback
        context.coordinator.onBlockedNavigation = onBlockedNavigation
        context.coordinator.onRuntimeError = onRuntimeError
        guard context.coordinator.lastHTML != html else { return }
        context.coordinator.lastHTML = html
        context.coordinator.prepareForDocumentReload()
        web.loadHTMLString(html, baseURL: nil)
    }

    static func dismantleNSView(_ web: WKWebView, coordinator: Coordinator) {
        coordinator.detach(from: web)
    }

    typealias Coordinator = GenerativeToolWebCoordinator
}
#else
struct GenerativeToolWebView: UIViewRepresentable {
    let html: String
    let onCallback: (GenerativeToolRequest) async -> GenerativeToolResult
    var onBlockedNavigation: ((String, String) -> Void)? = nil
    var onRuntimeError: ((ArtifactRuntimeError?) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onCallback: onCallback,
            onBlockedNavigation: onBlockedNavigation,
            onRuntimeError: onRuntimeError
        )
    }

    func makeUIView(context: Context) -> WKWebView {
        let web = makeConfiguredWebView(coordinator: context.coordinator)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        context.coordinator.onCallback = onCallback
        context.coordinator.onBlockedNavigation = onBlockedNavigation
        context.coordinator.onRuntimeError = onRuntimeError
        guard context.coordinator.lastHTML != html else { return }
        context.coordinator.lastHTML = html
        context.coordinator.prepareForDocumentReload()
        web.loadHTMLString(html, baseURL: nil)
    }

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        coordinator.detach(from: web)
    }

    typealias Coordinator = GenerativeToolWebCoordinator
}
#endif

/// 组装一个带桥接与安全锁的 WKWebView:document-start 注入 `window.kown` + `window.kown.sandbox`,
/// 注册名为 `kown` 的 message handler,挂接导航安全锁与弹窗拦截 UI delegate。
@MainActor
private func makeConfiguredWebView(coordinator: GenerativeToolWebCoordinator) -> WKWebView {
    let controller = WKUserContentController()
    controller.addUserScript(WKUserScript(
        source: kownBridgeJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    // 弱引用避免 controller → coordinator → webView 的保留环;dismantle 时也会显式 detach。
    controller.add(coordinator, name: GenerativeToolWebCoordinator.handlerName)
    let config = WKWebViewConfiguration()
    config.userContentController = controller
    let web = WKWebView(frame: .zero, configuration: config)
    web.navigationDelegate = coordinator
    web.uiDelegate = coordinator
    coordinator.webView = web
    return web
}

// MARK: - Coordinator:消息处理 + 外链导航安全锁 + 弹窗拦截

/// WebView 协调器:接 JS 回调、调 ViewModel/沙箱桥、回填结果;并强制拦截一切外部导航与新窗口弹窗。
/// `@MainActor` + 弱持 webView;闭包 onCallback 由 representable 每次 update 刷新(始终指向最新 ViewModel)。
@MainActor
final class GenerativeToolWebCoordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
    static let handlerName = "kown"

    var onCallback: (GenerativeToolRequest) async -> GenerativeToolResult
    var onBlockedNavigation: ((String, String) -> Void)?
    var onRuntimeError: ((ArtifactRuntimeError?) -> Void)?
    var lastHTML: String?
    weak var webView: WKWebView?
    /// 初始文档是否已开始加载 —— 之后任何非同源/外链导航一律拒绝。
    private var didLoadInitial = false

    init(
        onCallback: @escaping (GenerativeToolRequest) async -> GenerativeToolResult,
        onBlockedNavigation: ((String, String) -> Void)? = nil,
        onRuntimeError: ((ArtifactRuntimeError?) -> Void)? = nil
    ) {
        self.onCallback = onCallback
        self.onBlockedNavigation = onBlockedNavigation
        self.onRuntimeError = onRuntimeError
    }

    /// 即将调用 `loadHTMLString` 刷新工具文档时重置一次初始加载令牌。
    func prepareForDocumentReload() {
        didLoadInitial = false
        onRuntimeError?(nil)
    }

    /// 从 controller 摘掉自己 + 断开 delegate(dismantle 时调,防 WebKit 回调打到已废弃对象)。
    func detach(from web: WKWebView) {
        web.configuration.userContentController.removeScriptMessageHandler(forName: Self.handlerName)
        web.navigationDelegate = nil
        web.uiDelegate = nil
        onRuntimeError = nil
        webView = nil
    }

    // MARK: WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        // WebKit 在主线程派发;桥到 MainActor 安全地解析 + 处理。
        let body = message.body
        if let dict = body as? [String: Any], (dict["kind"] as? String) == "runtimeError" {
            let parsed = ArtifactRuntimeErrorBridge.parse(body: dict)
            if let err = parsed.error {
                onRuntimeError?(err)
            }
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard let request = GenerativeToolRequest(body: body) else { return }
            let result = await self.onCallback(request)
            self.resolve(result)
        }
    }

    /// 把结果回填给 JS:`window.kownResolve(<requestId>, <payload>)`。
    private func resolve(_ result: GenerativeToolResult) {
        guard let web = webView else { return }
        let idJSON = jsStringLiteral(result.requestID)
        let payload = result.payloadJSON()
        let js = "window.kownResolve && window.kownResolve(\(idJSON), \(payload));"
        web.evaluateJavaScript(js, completionHandler: nil)
    }

    /// 把字符串安全地包成 JS 字符串字面量(走 JSON 编码,转义引号/换行)。
    private func jsStringLiteral(_ s: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [s], options: [.fragmentsAllowed]),
           let arr = String(data: data, encoding: .utf8) {
            // ["..."] → 取中间的 "..."。
            return String(arr.dropFirst().dropLast())
        }
        return "\"\""
    }

    // MARK: WKNavigationDelegate(外链导航安全锁)

    /// 委托 `GenerativeToolNavigationGuard` 校验：仅放行初始离线 HTML 文档与页内锚点，其余外部跳转一律拦截。
    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        let decision = GenerativeToolNavigationGuard.evaluate(
            url: navigationAction.request.url,
            isInitialLoad: !didLoadInitial,
            isMainFrame: isMainFrame
        )
        switch decision {
        case .allow:
            if !didLoadInitial {
                didLoadInitial = true
            }
            return .allow
        case .block(let reason, let blockedURL):
            onBlockedNavigation?(reason, blockedURL)
            return .cancel
        }
    }

    // MARK: WKUIDelegate(拦截 target="_blank" / 新窗口弹窗)

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        let blocked = navigationAction.request.url?.absoluteString ?? "popup"
        onBlockedNavigation?("安全锁已拦截新窗口外链跳转", blocked)
        return nil
    }
}

// MARK: - 工具文档骨架(深浅色 + 视口 + 离线 CSP 安全外壳)

/// 把模型给的 HTML 包成可直接 loadHTMLString 的完整文档，并注入严格离线 CSP 策略头
/// 阻断外部 `<script>` / `fetch` / `XMLHttpRequest` / 外链图片 / `<iframe>`。
enum GenerativeToolHTMLBuilder {
    /// 严格离线 Content-Security-Policy：仅允许内联脚本/样式与 `data:`/`blob:` 本地图像，禁止任何网络外联。
    static let offlineCSPMetaTag = """
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; font-src data:; connect-src 'none'; frame-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none';">
    """

    static func document(_ src: String, dark: Bool, enforceCSP: Bool = true) -> String {
        let trimmed = src.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let isFullDoc = lower.contains("<!doctype") || lower.contains("<html")
        if isFullDoc {
            guard enforceCSP, !lower.contains("content-security-policy") else { return trimmed }
            return injectCSP(intoFullHTML: trimmed)
        }
        let bg = dark ? "#1c1c1e" : "#ffffff"
        let fg = dark ? "#e5e5e7" : "#1c1c1e"
        let csp = enforceCSP ? (offlineCSPMetaTag + "\n") : ""
        return """
        <!doctype html><html><head><meta charset="utf-8">
        \(csp)<meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
        html,body{margin:0;padding:14px;background:\(bg);color:\(fg);
        font-family:-apple-system,system-ui,sans-serif;line-height:1.5;}
        button,input,select,textarea{font:inherit;}
        </style></head>
        <body>\(trimmed)</body></html>
        """
    }

    private static func injectCSP(intoFullHTML html: String) -> String {
        if let headRange = html.range(of: "<head", options: [.caseInsensitive]),
           let closeBracket = html[headRange.upperBound...].firstIndex(of: ">") {
            let insertPos = html.index(after: closeBracket)
            var out = html
            out.insert(contentsOf: "\n" + offlineCSPMetaTag + "\n", at: insertPos)
            return out
        }
        return offlineCSPMetaTag + "\n" + html
    }
}

// MARK: - 生成式工具面板(Canvas + 数据沙箱桥接 + 原生图表/CSV 画布)

/// 「AI 现做交互工具」面板:展示当前 active 工具(WKWebView 渲染,带回调桥与外链安全锁),
/// 支持工具历史切换、「让 AI 改工具」、一键挂载会话数据到 `./inputs/` 沙箱，
/// 以及直接在原生离线数据画布中预览当前会话抽取出的交互图表与 CSV 数据表。
struct GenerativeToolPanel: View {
    @Bindable var viewModel: AppViewModel
    /// 嵌入 `DuoWorkbenchHostView` 第 3 标签页时隐藏重复顶栏，放宽最小列宽适配 Duo 半屏。
    var embeddedInWorkbench: Bool = false
    /// 可选工作台协调器，用于同步底部修改框的焦点状态给外层智能键盘避让。
    var coordinator: DuoWorkbenchCoordinator? = nil
    /// 笔记本上半屏紧凑布局模式。
    var isCompactClamshell: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    private enum PanelTab: String, CaseIterable {
        case tool
        case dataCanvas

        var title: String {
            switch self {
            case .tool: return "交互工具"
            case .dataCanvas: return "原生数据画布"
            }
        }
    }

    @State private var instruction = ""
    @State private var selectedTab: PanelTab = .tool
    @State private var sandboxManifest: SessionDataSandboxBridge.SessionMountManifest?
    @State private var sandboxNotice: String?
    @State private var blockedNavigationBanner: (reason: String, url: String)?
    @State private var runtimeError: ArtifactRuntimeError?
    @FocusState private var isReviseFocused: Bool

    private var currentSessionID: String {
        viewModel.selectedConversationID?.uuidString ?? "scratch-session"
    }

    /// 扫描当前流式/最近一轮所有模型及主席综合回答中自动抽取的图表与 CSV 数据产物。
    private var extractedDataArtifacts: [ArtifactExtractor.DataArtifactBlock] {
        let candidates = ArtifactSourceCandidate.candidates(from: viewModel)
        guard let target = ArtifactSourceCandidate.resolveDataArtifactCandidate(from: candidates),
              !target.text.isEmpty else { return [] }
        return ArtifactExtractor.extractDataArtifacts(target.text)
    }

    var body: some View {
        let content = VStack(spacing: 0) {
            if !embeddedInWorkbench {
                header
            } else {
                embeddedSubHeader
            }
            sandboxBridgeBar
            if let blocked = blockedNavigationBanner {
                blockedBanner(reason: blocked.reason, url: blocked.url)
            }
            Divider()
            if selectedTab == .dataCanvas {
                nativeDataCanvasBody
            } else if viewModel.generatingTool && viewModel.activeGenerativeTool == nil {
                generatingState
            } else if let tool = viewModel.activeGenerativeTool {
                toolBody(tool)
            } else if !extractedDataArtifacts.isEmpty {
                nativeDataCanvasBody
            } else {
                emptyState
            }
        }
        .frame(minWidth: embeddedInWorkbench ? 220 : 320)
        .onChange(of: viewModel.selectedConversationID) { _, _ in
            sandboxManifest = nil
            sandboxNotice = nil
            blockedNavigationBanner = nil
            runtimeError = nil
        }
        .onChange(of: isReviseFocused) { _, focused in
            coordinator?.setWorkbenchInputFocused(focused, source: "generativeTool")
        }
        .onDisappear {
            coordinator?.setWorkbenchInputFocused(false, source: "generativeTool")
        }
        .kownEraseToAnyView()

        if embeddedInWorkbench {
            content
        } else {
            #if os(iOS)
            content
                .background(Color.platformWindowBackground.ignoresSafeArea())
                .reclaimsStatusColumn()
            #else
            content
                .background(Color.platformWindowBackground.ignoresSafeArea())
            #endif
        }
    }

    @ViewBuilder
    private var embeddedSubHeader: some View {
        let tools = viewModel.generativeToolsForCurrentConversation
        let showPicker = !extractedDataArtifacts.isEmpty || viewModel.activeGenerativeTool != nil
        if showPicker || tools.count > 1 {
            HStack(spacing: 8) {
                if showPicker {
                    Picker("", selection: $selectedTab) {
                        ForEach(PanelTab.allCases, id: \.self) { tab in
                            Text(tab.title).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 190)
                }
                Spacer(minLength: 4)
                if tools.count > 1 && selectedTab == .tool {
                    toolHistoryMenu(tools: tools)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, isCompactClamshell ? 4 : 6)
        }
    }

    private func toolHistoryMenu(tools: [StoredGenerativeTool]) -> some View {
        Menu {
            ForEach(tools.reversed()) { t in
                Button {
                    viewModel.openGenerativeTool(t)
                } label: {
                    let mark = (viewModel.activeGenerativeTool?.id == t.id) ? "✓ " : ""
                    Text("\(mark)\(t.spec.title)\(t.version > 1 ? " · v\(t.version)" : "")")
                }
            }
        } label: {
            Image(systemName: "clock.arrow.circlepath")
                .foregroundStyle(.secondary)
                .frame(
                    minWidth: iPhoneDuoChromeMetrics.headerButtonSide,
                    minHeight: iPhoneDuoChromeMetrics.headerButtonSide
                )
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("工具历史")
        .help("工具历史")
    }

    // MARK: 头部(标题 + 视图切换 + 工具历史 + 关闭)

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "wand.and.stars")
                .foregroundStyle(ConversationMode.direct.kownTint)
            Text("交互画布")
                .font(.headline)

            if !extractedDataArtifacts.isEmpty || viewModel.activeGenerativeTool != nil {
                Picker("", selection: $selectedTab) {
                    ForEach(PanelTab.allCases, id: \.self) { tab in
                        Text(tab.title).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 190)
            }

            Spacer()

            let tools = viewModel.generativeToolsForCurrentConversation
            if tools.count > 1 && selectedTab == .tool {
                toolHistoryMenu(tools: tools)
            }
            Button {
                viewModel.showGenerativeToolPanel = false
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
                    .frame(
                        minWidth: iPhoneDuoChromeMetrics.headerButtonSide,
                        minHeight: iPhoneDuoChromeMetrics.headerButtonSide
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭交互画布")
            .help("关闭")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: 会话数据沙箱挂载条（./inputs/）

    @ViewBuilder
    private var sandboxBridgeBar: some View {
        let mountableCount = viewModel.attachments.filter {
            if case .image = $0 { return false }
            return true
        }.count
        if mountableCount > 0 || sandboxManifest != nil || sandboxNotice != nil {
            HStack(spacing: 8) {
                Image(systemName: "externaldrive.badge.checkmark")
                    .font(.caption)
                    .foregroundStyle(sandboxManifest != nil ? Color.green : Color.secondary)

                if let manifest = sandboxManifest, !manifest.mountedFiles.isEmpty {
                    Text("沙箱 ./inputs/ 已挂载 \(manifest.mountedFiles.count) 个文件")
                        .font(.caption2.weight(.medium))
                        .lineLimit(1)
                } else {
                    Text("待挂载数据附件：\(mountableCount) 个")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 4)

                if let notice = sandboxNotice {
                    Text(notice)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if mountableCount > 0 {
                    Button {
                        mountSessionAttachmentsToSandbox()
                    } label: {
                        Label(sandboxManifest == nil ? "挂载 ./inputs/" : "刷新挂载", systemImage: "tray.and.arrow.down")
                            .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("将当前会话 CSV/JSON/TSV/文本附件物化到会话专属 ./inputs/ 目录并开放给沙箱桥接")
                }

                if let manifest = sandboxManifest, !manifest.mountedFiles.isEmpty {
                    Button {
                        let prelude = SessionDataSandboxBridge.generatePrelude(for: manifest, language: .python)
                        Platform.copyText(prelude)
                        sandboxNotice = "已复制 Python 引导头"
                    } label: {
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .font(.caption2)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("复制 Python ./inputs/ 读取引导头")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Color.platformControlBackground.opacity(0.45))
        }
    }

    private func blockedBanner(reason: String, url: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.shield.fill")
                .foregroundStyle(.orange)
                .font(.caption)
            Text("\(reason)：\(url)")
                .font(.caption2)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            Button("复制链接") {
                Platform.copyText(url)
            }
            .buttonStyle(.borderless)
            .font(.caption2.weight(.semibold))
            Button {
                blockedNavigationBanner = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.12))
    }

    // MARK: 原生数据画布（InteractiveChartArtifactView + InteractiveCSVTableView）

    private var nativeDataCanvasBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                let artifacts = extractedDataArtifacts
                if artifacts.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "chart.bar.doc.horizontal")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(.tertiary)
                        Text("当前回答暂无原生图表或 CSV 数据块")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Text("当模型输出 ```chart / ```echarts / ```csv / ```tsv 代码块，或沙箱分析产出图表与表格时，将在此离线原生渲染。")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 20)
                    }
                    .frame(maxWidth: .infinity, minHeight: 220)
                } else {
                    ForEach(artifacts) { item in
                        if let spec = item.chartSpec {
                            InteractiveChartArtifactView(spec: spec)
                        } else if let table = item.csvTable {
                            InteractiveCSVTableView(model: table)
                        }
                    }
                }
            }
            .padding(14)
        }
    }

    // MARK: 工具主体(WebView + 修改栏)

    @ViewBuilder
    private func toolBody(_ tool: StoredGenerativeTool) -> some View {
        // 标题 / 说明条
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(tool.spec.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Label("外链安全锁已启用", systemImage: "lock.shield")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if !tool.spec.summary.isEmpty {
                Text(tool.spec.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)

        GenerativeToolWebView(
            html: GenerativeToolHTMLBuilder.document(tool.spec.html, dark: colorScheme == .dark),
            onCallback: { [weak viewModel] request in
                if GenerativeToolSandboxBridgeHandler.isSandboxCallback(request.callback) {
                    return await GenerativeToolSandboxBridgeHandler.handle(
                        request: request,
                        manifest: sandboxManifest,
                        codeExecEnabled: CodeExecToolState.shared.isEnabled
                    )
                }
                guard let viewModel else {
                    return .failure(requestID: request.requestID, error: "工具已关闭")
                }
                return await viewModel.handleToolCallback(request)
            },
            onBlockedNavigation: { reason, url in
                blockedNavigationBanner = (reason, url)
            },
            onRuntimeError: { err in
                runtimeError = err
            }
        )
        .id(webViewKey(tool))
        .background(Color.platformControlBackground)

        if let err = runtimeError {
            Divider()
            toolRuntimeErrorBanner(err)
        }

        Divider()
        reviseBar
    }

    private func toolRuntimeErrorBanner(_ err: ArtifactRuntimeError) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text("工具脚本运行报错（\(err.source)）")
                    .font(.caption2.weight(.bold))
                Text(err.conciseSummary)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            Button {
                let prompt = ArtifactRuntimeErrorBridge.buildToolSelfHealInstruction(error: err)
                runtimeError = nil
                viewModel.runToolRevision(instruction: prompt)
            } label: {
                Label("AI 自愈修复", systemImage: "wand.and.stars")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 30)
                    .background(Color.orange, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(viewModel.generatingTool)
            .accessibilityIdentifier("kown.toolSelfHealButton")

            Button {
                runtimeError = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.11))
        .accessibilityIdentifier("kown.toolRuntimeErrorBanner")
    }

    private func mountSessionAttachmentsToSandbox() {
        do {
            let manifest = try SessionDataSandboxBridge.materialize(
                attachments: viewModel.attachments,
                sessionID: currentSessionID
            )
            sandboxManifest = manifest
            sandboxNotice = manifest.mountedFiles.isEmpty
                ? "无可挂载文本/表格附件"
                : "就绪（\(manifest.mountedFiles.count) 文件）"
        } catch {
            sandboxNotice = "挂载失败：\(error.localizedDescription)"
        }
    }

    /// WebView 身份键:换会话 / 换工具 / 工具版本变化时强制重建底层 WebView,防复用后白屏
    ///(与 `ArtifactPreviewPanel.webViewKey` 同款思路)。
    private func webViewKey(_ tool: StoredGenerativeTool) -> String {
        let convID = viewModel.selectedConversationID?.uuidString ?? "-"
        return "\(convID)|\(tool.id.uuidString)|v\(tool.version)"
    }

    private var reviseBar: some View {
        let buttonSide = iPhoneDuoChromeMetrics.headerButtonSide
        return VStack(alignment: .leading, spacing: 6) {
            if let err = viewModel.generativeToolError {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(3)
            }
            HStack(spacing: 8) {
                TextField("让 AI 改这个工具…(如『加一个利率滑块』)", text: $instruction, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...3)
                    .focused($isReviseFocused)
                    .onSubmit { sendRevision() }
                if viewModel.generatingTool {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: buttonSide, height: buttonSide)
                } else {
                    Button {
                        sendRevision()
                    } label: {
                        Image(systemName: "paperplane.circle.fill")
                            .font(.title3)
                            .foregroundStyle(
                                instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? Color.secondary : ConversationMode.direct.kownTint
                            )
                            .frame(minWidth: buttonSide, minHeight: buttonSide)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("发送工具修改要求")
                    .help("按要求修改工具(产出新版本)")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, isCompactClamshell ? 4 : 8)
    }

    private func sendRevision() {
        let text = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        runtimeError = nil
        viewModel.runToolRevision(instruction: text)
        instruction = ""
    }

    // MARK: 空 / 生成中

    private var generatingState: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("正在为你现做交互工具…")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.platformControlBackground.opacity(0.4))
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "wand.and.stars.inverse")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.tertiary)
            if let err = viewModel.generativeToolError {
                Text(err)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            } else {
                Text("还没有交互工具")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text("在回答下方点「生成交互工具」,模型会为这个问题现做一个能用、能回调它的小工具。")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.platformControlBackground.opacity(0.4))
    }
}
