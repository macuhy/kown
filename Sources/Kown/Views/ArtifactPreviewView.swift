import SwiftUI
import WebKit

// MARK: - 画布运行时 JS / Mermaid 错误捕获与 AI 自愈桥（纯值/纯函数，跨平台可单测）

/// WebView 画布内捕获到的运行时 JavaScript / Promise / Mermaid 渲染错误。
struct ArtifactRuntimeError: Identifiable, Equatable, Hashable, Sendable {
    let id: UUID
    let message: String
    let source: String
    let line: Int?
    let column: Int?
    let timestamp: Date

    init(
        id: UUID = UUID(),
        message: String,
        source: String = "runtime",
        line: Int? = nil,
        column: Int? = nil,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.message = message
        self.source = source
        self.line = line
        self.column = column
        self.timestamp = timestamp
    }

    var conciseSummary: String {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if let line, line > 0 {
            if let col = column, col > 0 {
                return "第 \(line) 行第 \(col) 列：\(trimmed)"
            }
            return "第 \(line) 行：\(trimmed)"
        }
        return trimmed
    }
}

enum ArtifactRuntimeErrorBridge {
    static let handlerName = "kownArtifactError"

    /// document-start 注入的轻量错误监听脚本：捕获未处理 JS 异常、Promise 拒绝以及 Mermaid 渲染错误。
    static let errorCaptureUserScript = """
    (function () {
      if (window.__kownErrorHookInstalled) return;
      window.__kownErrorHookInstalled = true;
      function post(payload) {
        try {
          if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(handlerName)) {
            window.webkit.messageHandlers.\(handlerName).postMessage(payload);
          }
        } catch (_) {}
      }
      window.__kownReportRuntimeError = function (message, source, line, col) {
        var msg = String(message || '未知脚本错误').trim();
        if (!msg) return;
        post({
          kind: 'error',
          message: msg.slice(0, 600),
          source: String(source || 'runtime'),
          line: Number(line || 0),
          column: Number(col || 0)
        });
      };
      window.__kownClearRuntimeError = function () {
        post({ kind: 'clear' });
      };
      window.addEventListener('error', function (event) {
        var msg = (event && (event.message || (event.error && event.error.message))) || 'Script error';
        window.__kownReportRuntimeError(msg, 'window.onerror', event && event.lineno, event && event.colno);
      });
      window.addEventListener('unhandledrejection', function (event) {
        var reason = event ? event.reason : '';
        var msg = (reason && reason.message) ? reason.message : String(reason || 'Unhandled Promise rejection');
        window.__kownReportRuntimeError(msg, 'unhandledrejection', 0, 0);
      });
    })();
    """

    /// 解析 `WKScriptMessage.body`：若是 `"clear"` 信号返回 `nil`，若是有效错误返回 `ArtifactRuntimeError`。
    static func parse(body: Any) -> (isClear: Bool, error: ArtifactRuntimeError?) {
        guard let dict = body as? [String: Any] else { return (false, nil) }
        if (dict["kind"] as? String) == "clear" {
            return (true, nil)
        }
        guard let rawMsg = dict["message"] as? String else { return (false, nil) }
        let msg = rawMsg.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !msg.isEmpty else { return (false, nil) }
        let src = (dict["source"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawLine = (dict["line"] as? Int) ?? (dict["line"] as? Double).map { Int($0) }
        let rawCol = (dict["column"] as? Int) ?? (dict["column"] as? Double).map { Int($0) }
        let line = (rawLine ?? 0) > 0 ? rawLine : nil
        let col = (rawCol ?? 0) > 0 ? rawCol : nil
        return (false, ArtifactRuntimeError(
            message: String(msg.prefix(500)),
            source: (src?.isEmpty == false) ? src! : "runtime",
            line: line,
            column: col
        ))
    }

    /// 构造供 AI 自愈修复的精准修订指令，将报错位置与原因拼入要求同时要求保留原功能与样式。
    static func buildSelfHealInstruction(error: ArtifactRuntimeError, kind: ArtifactKind) -> String {
        let target: String
        switch kind {
        case .html: target = "HTML/JavaScript 页面"
        case .svg: target = "SVG 图形"
        case .mermaid: target = "Mermaid 图表语法"
        }
        return "请修复当前\(target)的运行时渲染错误（来源：\(error.source)）：「\(error.conciseSummary)」。请保持原有视觉风格与核心交互功能不变，确保修正后的代码零报错可正常运行。"
    }

    /// 构造供生成式交互工具 AI 自愈修复的修订指令。
    static func buildToolSelfHealInstruction(error: ArtifactRuntimeError) -> String {
        "请修复当前交互工具的 JavaScript 运行时报错（来源：\(error.source)）：「\(error.conciseSummary)」。保持现有界面和功能不变，修复异常并确保所有按钮与回调正常运行。"
    }
}

// MARK: - 跨平台 WKWebView 封装（支持 Mermaid 3.2MB 壳页面单次加载 + JS 增量更新 + 运行时错误捕获）

/// 渲染一段完整 HTML 文档或增量 Mermaid 图表的 WebView。
/// - 普通 HTML/SVG：Coordinator 记住上次加载的 html，避免相同内容重复 reload 闪烁；
/// - Mermaid：仅首次加载一次含离线 `mermaid.min.js` 的壳页面，后续流式/编辑更新仅调用
///   `evaluateJavaScript(window.__kownRenderMermaid(...))`，消除每 300ms 拼接 3.2MB 字符串与白闪；
/// - 错误自愈：document-start 注入轻量监听脚本，将 JS / Mermaid 运行时报错回调给宿主横幅。
#if os(macOS)
struct ArtifactWebView: NSViewRepresentable {
    let html: String
    var mermaidSource: String? = nil
    var isDark: Bool = false
    var onRuntimeError: ((ArtifactRuntimeError?) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(onRuntimeError: onRuntimeError)
    }

    func makeNSView(context: Context) -> WKWebView {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: ArtifactRuntimeErrorBridge.errorCaptureUserScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        controller.add(context.coordinator, name: ArtifactRuntimeErrorBridge.handlerName)
        let config = WKWebViewConfiguration()
        config.userContentController = controller
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) {
        context.coordinator.onRuntimeError = onRuntimeError
        context.coordinator.apply(html: html, mermaidSource: mermaidSource, isDark: isDark, to: web)
    }

    static func dismantleNSView(_ web: WKWebView, coordinator: Coordinator) {
        coordinator.detach(from: web)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var lastHTML: String?
        var loadedMermaidShell = false
        var isMermaidShellReady = false
        var lastMermaidSource: String?
        var lastMermaidDark: Bool?
        var pendingMermaidUpdate: (source: String, dark: Bool)?
        var onRuntimeError: ((ArtifactRuntimeError?) -> Void)?

        init(onRuntimeError: ((ArtifactRuntimeError?) -> Void)? = nil) {
            self.onRuntimeError = onRuntimeError
        }

        func detach(from web: WKWebView) {
            web.configuration.userContentController.removeScriptMessageHandler(forName: ArtifactRuntimeErrorBridge.handlerName)
            web.navigationDelegate = nil
            onRuntimeError = nil
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            let parsed = ArtifactRuntimeErrorBridge.parse(body: message.body)
            if parsed.isClear {
                onRuntimeError?(nil)
            } else if let err = parsed.error {
                onRuntimeError?(err)
            }
        }

        func apply(html: String, mermaidSource: String?, isDark: Bool, to web: WKWebView) {
            if let src = mermaidSource, let shell = ArtifactHTMLBuilder.mermaidShellDocument(dark: isDark) {
                if !loadedMermaidShell {
                    loadedMermaidShell = true
                    isMermaidShellReady = false
                    lastHTML = nil
                    lastMermaidSource = src
                    lastMermaidDark = isDark
                    pendingMermaidUpdate = (src, isDark)
                    onRuntimeError?(nil)
                    web.loadHTMLString(shell, baseURL: nil)
                    return
                }
                guard lastMermaidSource != src || lastMermaidDark != isDark else { return }
                lastMermaidSource = src
                lastMermaidDark = isDark
                if isMermaidShellReady {
                    let script = ArtifactHTMLBuilder.mermaidIncrementalUpdateScript(source: src, dark: isDark)
                    web.evaluateJavaScript(script, completionHandler: nil)
                } else {
                    pendingMermaidUpdate = (src, isDark)
                }
                return
            }

            loadedMermaidShell = false
            isMermaidShellReady = false
            pendingMermaidUpdate = nil
            lastMermaidSource = nil
            lastMermaidDark = nil
            guard lastHTML != html else { return }
            lastHTML = html
            onRuntimeError?(nil)
            web.loadHTMLString(html, baseURL: nil)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard loadedMermaidShell else { return }
            isMermaidShellReady = true
            if let pending = pendingMermaidUpdate {
                pendingMermaidUpdate = nil
                let script = ArtifactHTMLBuilder.mermaidIncrementalUpdateScript(
                    source: pending.source,
                    dark: pending.dark
                )
                webView.evaluateJavaScript(script, completionHandler: nil)
            }
        }
    }
}
#else
struct ArtifactWebView: UIViewRepresentable {
    let html: String
    var mermaidSource: String? = nil
    var isDark: Bool = false
    var onRuntimeError: ((ArtifactRuntimeError?) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(onRuntimeError: onRuntimeError)
    }

    func makeUIView(context: Context) -> WKWebView {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: ArtifactRuntimeErrorBridge.errorCaptureUserScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        controller.add(context.coordinator, name: ArtifactRuntimeErrorBridge.handlerName)
        let config = WKWebViewConfiguration()
        config.userContentController = controller
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.navigationDelegate = context.coordinator
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        context.coordinator.onRuntimeError = onRuntimeError
        context.coordinator.apply(html: html, mermaidSource: mermaidSource, isDark: isDark, to: web)
    }

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        coordinator.detach(from: web)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var lastHTML: String?
        var loadedMermaidShell = false
        var isMermaidShellReady = false
        var lastMermaidSource: String?
        var lastMermaidDark: Bool?
        var pendingMermaidUpdate: (source: String, dark: Bool)?
        var onRuntimeError: ((ArtifactRuntimeError?) -> Void)?

        init(onRuntimeError: ((ArtifactRuntimeError?) -> Void)? = nil) {
            self.onRuntimeError = onRuntimeError
        }

        func detach(from web: WKWebView) {
            web.configuration.userContentController.removeScriptMessageHandler(forName: ArtifactRuntimeErrorBridge.handlerName)
            web.navigationDelegate = nil
            onRuntimeError = nil
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            let parsed = ArtifactRuntimeErrorBridge.parse(body: message.body)
            if parsed.isClear {
                onRuntimeError?(nil)
            } else if let err = parsed.error {
                onRuntimeError?(err)
            }
        }

        func apply(html: String, mermaidSource: String?, isDark: Bool, to web: WKWebView) {
            if let src = mermaidSource, let shell = ArtifactHTMLBuilder.mermaidShellDocument(dark: isDark) {
                if !loadedMermaidShell {
                    loadedMermaidShell = true
                    isMermaidShellReady = false
                    lastHTML = nil
                    lastMermaidSource = src
                    lastMermaidDark = isDark
                    pendingMermaidUpdate = (src, isDark)
                    onRuntimeError?(nil)
                    web.loadHTMLString(shell, baseURL: nil)
                    return
                }
                guard lastMermaidSource != src || lastMermaidDark != isDark else { return }
                lastMermaidSource = src
                lastMermaidDark = isDark
                if isMermaidShellReady {
                    let script = ArtifactHTMLBuilder.mermaidIncrementalUpdateScript(source: src, dark: isDark)
                    web.evaluateJavaScript(script, completionHandler: nil)
                } else {
                    pendingMermaidUpdate = (src, isDark)
                }
                return
            }

            loadedMermaidShell = false
            isMermaidShellReady = false
            pendingMermaidUpdate = nil
            lastMermaidSource = nil
            lastMermaidDark = nil
            guard lastHTML != html else { return }
            lastHTML = html
            onRuntimeError?(nil)
            web.loadHTMLString(html, baseURL: nil)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard loadedMermaidShell else { return }
            isMermaidShellReady = true
            if let pending = pendingMermaidUpdate {
                pendingMermaidUpdate = nil
                let script = ArtifactHTMLBuilder.mermaidIncrementalUpdateScript(
                    source: pending.source,
                    dark: pending.dark
                )
                webView.evaluateJavaScript(script, completionHandler: nil)
            }
        }
    }
}
#endif

// MARK: - Artifact → 完整 HTML 文档

/// 把抽出的 artifact 包成可直接 loadHTMLString 的完整 HTML 文档。
/// Mermaid 走**内联离线 mermaid.min.js**(绝不引 CDN,也绝不 `Bundle.module`)。
enum ArtifactHTMLBuilder {
    /// 内联一次读取的 mermaid.min.js(找不到返回 nil → mermaid 退化为显示源码提示)。
    /// 走 `Bundle.main` + resourcePath 兜底链,与 ChangelogService 一致,App Translocation 下也安全。
    static let mermaidJS: String? = loadMermaidJS()

    private static func loadMermaidJS() -> String? {
        if let url = Bundle.main.url(forResource: "mermaid.min", withExtension: "js"),
           let s = try? String(contentsOf: url, encoding: .utf8) { return s }
        if let resPath = Bundle.main.resourcePath {
            for candidate in ["mermaid.min.js", "Kown_Kown.bundle/mermaid.min.js"] {
                let p = (resPath as NSString).appendingPathComponent(candidate)
                if let s = try? String(contentsOfFile: p, encoding: .utf8) { return s }
            }
        }
        return nil
    }

    static func document(for block: ArtifactBlock, dark: Bool) -> String {
        switch block.kind {
        case .html:
            return htmlDocument(block.source, dark: dark)
        case .svg:
            return svgDocument(block.source, dark: dark)
        case .mermaid:
            return mermaidDocument(block.source, dark: dark)
        }
    }

    private static func bodyBG(_ dark: Bool) -> String { dark ? "#1c1c1e" : "#ffffff" }
    private static func fg(_ dark: Bool) -> String { dark ? "#e5e5e7" : "#1c1c1e" }

    /// 已经是完整文档(含 <html>/<!doctype>)就原样用;否则包一层最小骨架。
    private static func htmlDocument(_ src: String, dark: Bool) -> String {
        let lower = src.lowercased()
        if lower.contains("<!doctype") || lower.contains("<html") { return src }
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>html,body{margin:0;padding:12px;background:\(bodyBG(dark));color:\(fg(dark));
        font-family:-apple-system,system-ui,sans-serif;}</style></head>
        <body>\(src)</body></html>
        """
    }

    private static func svgDocument(_ src: String, dark: Bool) -> String {
        """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=5">
        <style>html,body{margin:0;min-height:100%;background:\(bodyBG(dark));
        display:flex;align-items:center;justify-content:center;}
        svg{max-width:100%;max-height:100vh;height:auto;}</style></head>
        <body>\(src)</body></html>
        """
    }

    /// 供 `ArtifactWebView` 复用的 Mermaid 静态壳页面：仅内联一次 3.2MB `mermaid.min.js`，
    /// 暴露 `window.__kownRenderMermaid(src, theme)` 接收轻量 JS 增量更新，消除流式重复拼接与白闪。
    static func mermaidShellDocument(dark: Bool) -> String? {
        guard let js = mermaidJS else { return nil }
        return mermaidShellDocument(scriptBody: js, dark: dark)
    }

    /// 可注入脚本体的壳页面生成器（供单元测试无需磁盘加载 3.2MB 脚本即可验证协议）。
    static func mermaidShellDocument(scriptBody: String, dark: Bool) -> String {
        """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=5">
        <style>html,body{margin:0;padding:12px;background:\(bodyBG(dark));color:\(fg(dark));
        font-family:-apple-system,system-ui,sans-serif;display:flex;align-items:center;justify-content:center;min-height:calc(100vh - 24px);}
        #mermaid-root{max-width:100%;width:100%;display:flex;justify-content:center;}
        #mermaid-root svg{max-width:100%;height:auto;}</style>
        <script>\(scriptBody)</script></head>
        <body>
        <div id="mermaid-root"></div>
        <script>
        (function() {
            var renderSeq = 0;
            window.__kownRenderMermaid = function(src, theme) {
                var root = document.getElementById("mermaid-root");
                if (!root) return;
                var isDark = theme === "dark";
                document.documentElement.style.background = isDark ? "#1c1c1e" : "#ffffff";
                document.body.style.background = isDark ? "#1c1c1e" : "#ffffff";
                document.body.style.color = isDark ? "#e5e5e7" : "#1c1c1e";
                if (typeof mermaid === "undefined") {
                    root.textContent = src || "";
                    return;
                }
                renderSeq += 1;
                var mySeq = renderSeq;
                var id = "kown_mmd_" + mySeq;
                try {
                    mermaid.initialize({ startOnLoad: false, theme: theme || "default", securityLevel: "strict" });
                    var result = mermaid.render(id, src || "");
                    if (result && typeof result.then === "function") {
                        result.then(function(res) {
                            if (mySeq !== renderSeq) return;
                            root.innerHTML = (res && res.svg) ? res.svg : String(res || "");
                            if (res && typeof res.bindFunctions === "function") { res.bindFunctions(root); }
                            if (window.__kownClearRuntimeError) { window.__kownClearRuntimeError(); }
                        }).catch(function(err) {
                            if (mySeq !== renderSeq) return;
                            var msg = (err && err.message) ? err.message : String(err || "Mermaid 语法错误");
                            var pre = document.createElement("pre");
                            pre.textContent = "等待完整语法或渲染失败: " + msg;
                            root.innerHTML = "";
                            root.appendChild(pre);
                            if (window.__kownReportRuntimeError) { window.__kownReportRuntimeError(msg, "mermaid", 0, 0); }
                        });
                    } else if (typeof result === "string") {
                        root.innerHTML = result;
                        if (window.__kownClearRuntimeError) { window.__kownClearRuntimeError(); }
                    }
                } catch (e) {
                    var msg = (e && e.message) ? e.message : String(e || "Mermaid 渲染异常");
                    var pre = document.createElement("pre");
                    pre.textContent = "等待完整语法或渲染失败: " + msg;
                    root.innerHTML = "";
                    root.appendChild(pre);
                    if (window.__kownReportRuntimeError) { window.__kownReportRuntimeError(msg, "mermaid", 0, 0); }
                }
            };
        })();
        </script>
        </body></html>
        """
    }

    /// 生成增量刷新 Mermaid 图表的轻量 JS 调用脚本（仅编码图表源码与主题名，通常几十至几百字节）。
    static func mermaidIncrementalUpdateScript(source: String, dark: Bool) -> String {
        let theme = dark ? "dark" : "default"
        let encodedSource: String
        if let data = try? JSONSerialization.data(withJSONObject: [source], options: []),
           let arrayStr = String(data: data, encoding: .utf8),
           arrayStr.count >= 2 {
            encodedSource = String(arrayStr.dropFirst().dropLast())
        } else {
            let escaped = source
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: "\\n")
                .replacingOccurrences(of: "\r", with: "\\r")
            encodedSource = "\"\(escaped)\""
        }
        return "window.__kownRenderMermaid && window.__kownRenderMermaid(\(encodedSource), \"\(theme)\");"
    }

    private static func mermaidDocument(_ src: String, dark: Bool) -> String {
        guard let js = mermaidJS else {
            return htmlDocument("<pre>未能加载 mermaid 渲染库,以下为源码:\n\n\(escapeHTML(src))</pre>", dark: dark)
        }
        let theme = dark ? "dark" : "default"
        // 源码放进 <div class="mermaid"> 文本节点,避免被当 HTML 解析;mermaid 读 textContent。
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=5">
        <style>html,body{margin:0;padding:12px;background:\(bodyBG(dark));
        display:flex;align-items:center;justify-content:center;}
        .mermaid{max-width:100%;}</style>
        <script>\(js)</script></head>
        <body>
        <div class="mermaid">\(escapeHTML(src))</div>
        <script>
        try { mermaid.initialize({ startOnLoad: true, theme: "\(theme)", securityLevel: "strict" }); }
        catch (e) { document.body.innerHTML = "<pre>渲染失败:" + e + "</pre>"; }
        </script>
        </body></html>
        """
    }

    private static func escapeHTML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}

extension ArtifactSourceCandidate {
    /// 扫描当前流式 `liveStates`、最近一轮 `chairSummary`、`synthesizedConclusion` 与全部 `orderedPanelConfigs` 回答，
    /// 彻底解决多模型议会/对比下 Model 1 无代码块、Model 2 或主席综合有代码块时右侧空态问题。
    @MainActor
    static func candidates(from viewModel: AppViewModel) -> [ArtifactSourceCandidate] {
        var result: [ArtifactSourceCandidate] = []
        var seenLiveIDs = Set<UUID>()

        // 1. 流式 liveStates（按面板顺序优先，再兜底其余活跃流式模型）
        let sendPanel = viewModel.providersForCurrentSend().panel
        for cfg in sendPanel {
            if let state = viewModel.liveStates[cfg.id], !state.text.isEmpty {
                seenLiveIDs.insert(cfg.id)
                result.append(ArtifactSourceCandidate(
                    id: "live:\(cfg.id.uuidString)",
                    label: cfg.displayName,
                    text: state.text,
                    isLive: true,
                    providerID: cfg.id,
                    turnID: nil
                ))
            }
        }
        let extraLiveKeys = viewModel.liveStates.keys
            .filter { !seenLiveIDs.contains($0) }
            .sorted { $0.uuidString < $1.uuidString }
        for providerID in extraLiveKeys {
            if let state = viewModel.liveStates[providerID], !state.text.isEmpty {
                let name = viewModel.providers.first(where: { $0.id == providerID })?.displayName ?? "模型"
                result.append(ArtifactSourceCandidate(
                    id: "live:\(providerID.uuidString)",
                    label: name,
                    text: state.text,
                    isLive: true,
                    providerID: providerID,
                    turnID: nil
                ))
            }
        }

        // 2. 若当前未在流式或流式为空，扫描最近一轮的 chairSummary / synthesizedConclusion / 全量面板模型
        if result.isEmpty, let turn = viewModel.selectedConversation?.turns.last {
            if let chair = turn.chairSummary, !chair.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result.append(ArtifactSourceCandidate(
                    id: "turn:\(turn.id.uuidString):chair",
                    label: "主席综合",
                    text: chair,
                    isLive: false,
                    providerID: nil,
                    turnID: turn.id
                ))
            }
            if let synth = turn.synthesizedConclusion?.text,
               !synth.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result.append(ArtifactSourceCandidate(
                    id: "turn:\(turn.id.uuidString):synthesis",
                    label: "综合结论",
                    text: synth,
                    isLive: false,
                    providerID: nil,
                    turnID: turn.id
                ))
            }
            var seenPanelIDs = Set<String>()
            for cfg in turn.orderedPanelConfigs {
                let key = cfg.id.uuidString
                seenPanelIDs.insert(key)
                if let text = turn.responses[key], !text.isEmpty {
                    result.append(ArtifactSourceCandidate(
                        id: "turn:\(turn.id.uuidString):panel:\(key)",
                        label: cfg.displayName,
                        text: text,
                        isLive: false,
                        providerID: cfg.id,
                        turnID: turn.id
                    ))
                }
            }
            for key in turn.responses.keys.sorted() where !seenPanelIDs.contains(key) {
                if let text = turn.responses[key], !text.isEmpty {
                    result.append(ArtifactSourceCandidate(
                        id: "turn:\(turn.id.uuidString):extra:\(key)",
                        label: "模型回复",
                        text: text,
                        isLive: false,
                        providerID: UUID(uuidString: key),
                        turnID: turn.id
                    ))
                }
            }
        }

        return result
    }
}

// MARK: - 预览面板(Canvas)

/// Artifacts Canvas 面板:从当前(流式 / 最近一轮)全模型回答里抽 artifact,
/// 预览 / 源码两种模式 — 源码可编辑(0.5s 防抖实时重渲染),底部可「让 AI 修改」,
/// 每次保存 / AI 修改生成一个版本(v1 原始),版本按会话持久化(`ArtifactVersionStore`)。
/// 节流(0.30s)重抽,避免在每次流式 flush(~20Hz)上重 parse + 重建 HTML。
struct ArtifactPreviewPanel: View {
    @Bindable var viewModel: AppViewModel
    /// 嵌入 `DuoWorkbenchHostView` 时隐藏重复外层标题与关闭按钮，并放宽最小列宽适配 Duo 内屏半屏。
    var embeddedInWorkbench: Bool = false
    /// 可选传入的工作台协调器，用于实时同步输入框焦点给外层动态开关 `.ignoresSafeArea(.keyboard)`。
    var coordinator: DuoWorkbenchCoordinator? = nil
    /// 笔记本上半屏紧凑模式（收紧头栏内边距释放垂直画布高度）。
    var isCompactClamshell: Bool = false
    /// 可选自定义关闭回调（默认关闭 `viewModel.showArtifactPanel`）。
    var onClose: (() -> Void)? = nil
    @Environment(\.colorScheme) private var colorScheme

    private enum EditorFocusField: Hashable {
        case sourceEditor
        case aiInstruction
        case aiFocus
    }

    private enum ViewMode: String, CaseIterable {
        case preview, code
        var displayName: String { self == .preview ? "预览" : "源码" }
    }

    private struct SourceToken: Equatable {
        let conversationID: UUID?
        let turnID: UUID?
        let selectedSourceID: String?
        let totalCharCount: Int
        let sourceCount: Int
        let isRunning: Bool
    }

    private enum CanvasItemID: Hashable, Equatable {
        case web(Int)
        case data(Int)
    }

    private struct CanvasItem: Identifiable, Equatable {
        enum Payload: Equatable {
            case web(ArtifactBlock)
            case data(ArtifactExtractor.DataArtifactBlock)
        }

        let id: CanvasItemID
        let ordinal: Int
        let payload: Payload

        var displayName: String {
            switch payload {
            case .web(let block): return block.kind.displayName
            case .data(let block): return block.kind.displayName
            }
        }

        var symbol: String {
            switch payload {
            case .web(let block): return block.kind.symbol
            case .data(let block): return block.kind.symbol
            }
        }

        var source: String {
            switch payload {
            case .web(let block): return block.source
            case .data(let block): return block.source
            }
        }

        var isClosed: Bool {
            switch payload {
            case .web(let block): return block.isClosed
            case .data(let block): return block.isClosed
            }
        }

        var webBlock: ArtifactBlock? {
            if case .web(let block) = payload { return block }
            return nil
        }

        var dataBlock: ArtifactExtractor.DataArtifactBlock? {
            if case .data(let block) = payload { return block }
            return nil
        }

        /// 为持久化版本存储生成互不冲突的块编号（传统 Web 块保持原 ID，数据画布块从 10_000 起始）。
        var versionBlockID: Int {
            switch payload {
            case .web(let block): return block.id
            case .data(let block): return 10_000 + block.id
            }
        }
    }

    @State private var sourceCandidates: [ArtifactSourceCandidate] = []
    @State private var selectedSourceID: String?
    @State private var items: [CanvasItem] = []
    @State private var selectedItemID: CanvasItemID?
    @State private var renderedHTML: String = ""
    @State private var activeMermaidSource: String?
    @State private var lastSourceHash: Int = 0
    @FocusState private var focusedField: EditorFocusField?

    // Canvas 化:编辑 / 版本 / AI 修改状态
    @State private var viewMode: ViewMode = .preview
    @State private var draft: String = ""
    @State private var draftDirty = false
    @State private var versions: [ArtifactVersion] = []
    @State private var selectedVersionID: UUID?     // nil = 跟随最新版本
    @State private var activeKey: String?           // 当前 artifact 的持久化键
    @State private var renderDebounce: Task<Void, Never>?
    @State private var aiInstruction = ""
    @State private var aiFocus = ""
    @State private var showFocusField = false
    @State private var isRevising = false
    @State private var reviseError: String?
    @State private var runtimeError: ArtifactRuntimeError?
    @State private var publishPayload: ArtifactPublishPayload?   // 非 nil 时弹「发布到 GitHub Pages」sheet

    @State private var refreshTask: Task<Void, Never>?
    @State private var lastRefreshAt: Date = .distantPast
    private static let refreshInterval: TimeInterval = 0.30

    var body: some View {
        let stage1 = VStack(spacing: 0) {
            if !embeddedInWorkbench {
                header
            } else if !items.isEmpty || artifactBearingSources.count > 1 {
                embeddedBlockHeader
            }
            if !items.isEmpty {
                canvasToolbar
            }
            Divider()
            if items.isEmpty {
                emptyState
            } else if viewMode == .code {
                sourceEditor
            } else if let dataBlock = currentDataBlock {
                nativeDataPreview(for: dataBlock)
            } else {
                ArtifactWebView(
                    html: renderedHTML,
                    mermaidSource: activeMermaidSource,
                    isDark: colorScheme == .dark,
                    onRuntimeError: { err in
                        if !viewModel.isRunning || err == nil {
                            runtimeError = err
                        }
                    }
                )
                .id(webViewKey)
                .background(Color.platformControlBackground)
            }
            if viewMode == .preview, let block = currentBlock, let err = runtimeError {
                Divider()
                runtimeErrorBanner(err, kind: block.kind)
            }
            if currentBlock != nil {
                Divider()
                aiReviseBar
            }
        }
        .frame(minWidth: embeddedInWorkbench ? 220 : 280)
        .onAppear { refresh(force: true) }
        .onChange(of: sourceToken) { _, _ in scheduleRefresh(force: false) }
        .onChange(of: viewModel.isRunning) { _, _ in scheduleRefresh(force: true) }
        .kownEraseToAnyView()

        stage1
            .onChange(of: viewModel.selectedConversationID) { _, _ in
                selectedSourceID = nil
                scheduleRefresh(force: true)
            }
            .onChange(of: colorScheme) { _, _ in rebuildHTML() }
            .onChange(of: focusedField) { _, next in
                coordinator?.setWorkbenchInputFocused(next != nil, source: "artifactPreview")
            }
            .onDisappear {
                refreshTask?.cancel()
                renderDebounce?.cancel()
                coordinator?.setWorkbenchInputFocused(false, source: "artifactPreview")
            }
            .sheet(item: $publishPayload) { payload in
                ArtifactPublishSheet(payload: payload)
            }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "rectangle.righthalf.inset.filled")
                    .foregroundStyle(ConversationMode.direct.kownTint)
                Text("Canvas")
                    .font(.headline)
                Spacer()
                if items.count > 1 {
                    Picker("", selection: Binding(
                        get: { selectedItemID ?? items.last?.id ?? .web(0) },
                        set: { selectedItemID = $0; syncArtifactState(); rebuildHTML() }
                    )) {
                        ForEach(items) { item in
                            Text("\(item.displayName) #\(item.ordinal + 1)").tag(item.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .fixedSize()
                } else if let only = items.first {
                    Text(only.displayName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Button {
                    if let onClose {
                        onClose()
                    } else {
                        viewModel.showArtifactPanel = false
                    }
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
                .accessibilityLabel("关闭 Canvas 预览")
                .help("关闭预览")
            }
            if artifactBearingSources.count > 1 {
                sourceSwitcherStrip
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var artifactBearingSources: [ArtifactSourceCandidate] {
        sourceCandidates.filter(\.hasArtifacts)
    }

    @ViewBuilder
    private var sourceSwitcherStrip: some View {
        let sources = artifactBearingSources
        if sources.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(sources) { candidate in
                        let isSelected = candidate.id == selectedSourceID
                        Button {
                            selectedSourceID = candidate.id
                            refresh(force: true)
                        } label: {
                            Text(candidate.pillLabel)
                                .font(.caption2.weight(.bold))
                                .lineLimit(1)
                                .foregroundStyle(isSelected ? Color.white : Color.primary.opacity(0.8))
                                .padding(.horizontal, 9)
                                .frame(minHeight: isCompactClamshell ? 30 : 34)
                                .background(
                                    isSelected ? ConversationMode.direct.kownTint : Color.platformControlBackground.opacity(0.75),
                                    in: Capsule()
                                )
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("kown.canvasSource.\(candidate.id)")
                    }
                }
            }
        } else if let active = sourceCandidates.first(where: { $0.id == selectedSourceID }),
                  sourceCandidates.count > 1 {
            Text(active.label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.platformControlBackground.opacity(0.7), in: Capsule())
                .lineLimit(1)
        }
    }

    /// 嵌入 `DuoWorkbenchHostView` 时只保留紧凑的多模型来源胶囊与 artifact 切换条，避免与工作台顶栏重复。
    private var embeddedBlockHeader: some View {
        HStack(spacing: 8) {
            sourceSwitcherStrip
            if items.count > 1 {
                Picker("", selection: Binding(
                    get: { selectedItemID ?? items.last?.id ?? .web(0) },
                    set: { selectedItemID = $0; syncArtifactState(); rebuildHTML() }
                )) {
                    ForEach(items) { item in
                        Text("\(item.displayName) #\(item.ordinal + 1)").tag(item.id)
                    }
                }
                .pickerStyle(.menu)
                .fixedSize()
            } else if let only = items.first {
                Label(only.displayName, systemImage: only.symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.top, isCompactClamshell ? 4 : 8)
        .padding(.bottom, isCompactClamshell ? 2 : 4)
    }

    /// 第二行工具栏:预览/源码切换 + 版本历史 + 手动保存。
    private var canvasToolbar: some View {
        HStack(spacing: 10) {
            Picker("", selection: $viewMode) {
                ForEach(ViewMode.allCases, id: \.self) { m in
                    Text(m.displayName).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 150)

            if versions.count > 1 {
                versionMenu
            }

            Spacer()

            if draftDirty {
                Button {
                    saveDraft()
                } label: {
                    Label("保存", systemImage: "checkmark.circle")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .disabled(!canEdit)
                .help("把当前修改保存为新版本")

                Button {
                    discardDraft()
                } label: {
                    Label("还原", systemImage: "arrow.uturn.backward")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .help("放弃未保存的修改")
            }

            // 仅连接了 GitHub 才显示发布入口。
            if viewModel.gitHubConnected {
                Button {
                    preparePublish()
                } label: {
                    Label("发布", systemImage: "globe")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .disabled(currentBlock == nil)
                .help("发布到 GitHub Pages…")
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, isCompactClamshell ? 4 : 8)
    }

    /// 组装发布 sheet 的输入:当前展示的源码 → 自包含 HTML(浅色,公开页面),
    /// 默认 slug 优先沿用上次发布的(覆盖更新),否则取会话标题拼音化 / 短 hash。
    private func preparePublish() {
        guard let block = currentBlock else { return }
        let src = draftDirty ? draft : (baseSource ?? block.source)
        let effective = ArtifactBlock(id: block.id, kind: block.kind, source: src, isClosed: block.isClosed)
        let html = ArtifactHTMLBuilder.document(for: effective, dark: false)
        let key = persistenceKey
        let previous = key.flatMap { ArtifactPublishMemory.slug(for: $0) }
        let slug = previous ?? GitHubPagesPublisher.defaultSlug(
            title: viewModel.selectedConversation?.title,
            fallbackSeed: key ?? src
        )
        publishPayload = ArtifactPublishPayload(
            html: html, defaultSlug: slug, artifactKey: key, previousSlug: previous)
    }

    /// 版本历史菜单:v1 原始 → vN 最新,可切换回看任意版本。
    private var versionMenu: some View {
        Menu {
            ForEach(Array(versions.enumerated()), id: \.element.id) { idx, v in
                Button {
                    selectedVersionID = (idx == versions.count - 1) ? nil : v.id
                    draft = v.source
                    draftDirty = false
                    reviseError = nil
                    rebuildHTML()
                } label: {
                    let mark = (effectiveVersion?.id == v.id) ? "✓ " : ""
                    Text("\(mark)v\(idx + 1) · \(v.origin.displayName) · \(v.createdAt.formatted(date: .omitted, time: .shortened))")
                }
            }
        } label: {
            Label(currentVersionLabel, systemImage: "clock.arrow.circlepath")
                .font(.caption.weight(.semibold))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("版本历史")
    }

    private var currentVersionLabel: String {
        guard let v = effectiveVersion,
              let idx = versions.firstIndex(where: { $0.id == v.id }) else { return "v1" }
        return "v\(idx + 1)/\(versions.count)"
    }

    // MARK: - 源码编辑

    /// 等宽 TextEditor;改动 0.5s 防抖重渲染(切回预览即见),保存才生成版本。
    /// 性能:纯文本编辑器、无语法高亮 / attributed 重排,大文本不会卡输入(0.21.1 的教训)。
    private var sourceEditor: some View {
        TextEditor(text: Binding(
            get: { draft },
            set: { newValue in
                guard newValue != draft else { return }
                draft = newValue
                draftDirty = (newValue != (baseSource ?? ""))
                scheduleRender()
            }
        ))
        .font(.system(.footnote, design: .monospaced))
        .autocorrectionDisabled()
        #if os(iOS)
        .textInputAutocapitalization(.never)
        #endif
        .focused($focusedField, equals: .sourceEditor)
        .kownSocialTextEditorKeyboardAccessory()
        .scrollContentBackground(.hidden)
        .padding(.horizontal, 8)
        .background(Color.platformTextBackground)
        .disabled(!canEdit && !draftDirty)
        .overlay(alignment: .bottomTrailing) {
            if !canEdit {
                Text(viewModel.isRunning ? "回答生成中,完成后可编辑" : "此内容暂不可编辑")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(6)
                    .background(.thinMaterial, in: Capsule())
                    .padding(10)
            }
        }
    }

    // MARK: - 运行时 JS / Mermaid 报错自愈横幅

    private func runtimeErrorBanner(_ err: ArtifactRuntimeError, kind: ArtifactKind) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text("检测到画布运行错误（\(err.source)）")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.primary)
                Text(err.conciseSummary)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            Button {
                let prompt = ArtifactRuntimeErrorBridge.buildSelfHealInstruction(error: err, kind: kind)
                aiInstruction = prompt
                if canEdit && !isRevising {
                    sendAIRevision()
                }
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
            .disabled(isRevising)
            .accessibilityIdentifier("kown.artifactSelfHealButton")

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
            .accessibilityLabel("忽略画布运行错误")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.11))
        .accessibilityIdentifier("kown.artifactRuntimeErrorBanner")
    }

    // MARK: - 让 AI 修改

    private var aiReviseBar: some View {
        let buttonSide = iPhoneDuoChromeMetrics.headerButtonSide
        return VStack(alignment: .leading, spacing: 6) {
            if let err = reviseError {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }
            if showFocusField {
                TextField("重点片段(可选)— 粘贴要重点修改的源码片段", text: $aiFocus, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.caption, design: .monospaced))
                    .lineLimit(1...3)
                    .focused($focusedField, equals: .aiFocus)
            }
            HStack(spacing: 8) {
                Button {
                    showFocusField.toggle()
                    if !showFocusField { aiFocus = "" }
                } label: {
                    Image(systemName: showFocusField ? "text.badge.minus" : "text.badge.plus")
                        .foregroundStyle(showFocusField ? ConversationMode.direct.kownTint : Color.secondary)
                        .frame(minWidth: buttonSide, minHeight: buttonSide)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showFocusField ? "隐藏重点片段输入框" : "附上要重点修改的源码片段")
                .help("附上要重点修改的源码片段")

                TextField("让 AI 修改这个 artifact…", text: $aiInstruction, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...3)
                    .focused($focusedField, equals: .aiInstruction)
                    .onSubmit { sendAIRevision() }

                if isRevising {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: buttonSide, height: buttonSide)
                } else {
                    Button {
                        sendAIRevision()
                    } label: {
                        Image(systemName: "paperplane.circle.fill")
                            .font(.title3)
                            .foregroundStyle(
                                aiInstruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !canEdit
                                    ? Color.secondary : ConversationMode.direct.kownTint
                            )
                            .frame(minWidth: buttonSide, minHeight: buttonSide)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(aiInstruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !canEdit)
                    .accessibilityLabel("发送修改要求")
                    .help("发送修改要求(结果作为新版本,不进对话)")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, isCompactClamshell ? 4 : 8)
    }

    @ViewBuilder
    private func nativeDataPreview(for dataBlock: ArtifactExtractor.DataArtifactBlock) -> some View {
        let effectiveSource = draftDirty ? draft : (baseSource ?? dataBlock.source)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                switch dataBlock.kind {
                case .chartJSON:
                    if let spec = InteractiveChartSpec.parse(effectiveSource) ?? dataBlock.chartSpec {
                        InteractiveChartArtifactView(spec: spec)
                    } else {
                        dataParseFallbackView(
                            title: "图表 JSON 暂无法解析",
                            hint: "请切换到「源码」检查 JSON 结构或等待流式输出完成。"
                        )
                    }
                case .csvTable:
                    let forcedDelimiter: Character? = dataBlock.languageHint.contains("tsv") ? "\t" : nil
                    if let model = InteractiveCSVTableModel.parse(effectiveSource, forcedDelimiter: forcedDelimiter) ?? dataBlock.csvTable {
                        InteractiveCSVTableView(model: model)
                    } else {
                        dataParseFallbackView(
                            title: "表格数据暂无法解析",
                            hint: "请切换到「源码」检查 CSV/TSV 格式或等待流式输出完成。"
                        )
                    }
                }
            }
            .padding(12)
        }
        .background(Color.platformControlBackground)
    }

    private func dataParseFallbackView(title: String, hint: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.title2)
                .foregroundStyle(.orange)
            Text(title)
                .font(.callout.weight(.semibold))
            Text(hint)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "rectangle.dashed")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.tertiary)
            Text("当前回答里没有可预览的内容")
                .font(.callout)
                .foregroundStyle(.secondary)
            Text("当模型输出 ```html / ```svg / ```mermaid / ```chart / ```echarts / ```csv / ```tsv 代码块时,这里会实时渲染。")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.platformControlBackground.opacity(0.4))
    }

    // MARK: - 当前 artifact / 版本解析

    private var currentItem: CanvasItem? {
        guard let id = selectedItemID ?? items.last?.id else { return nil }
        return items.first(where: { $0.id == id })
    }

    private var currentBlock: ArtifactBlock? {
        currentItem?.webBlock
    }

    private var currentDataBlock: ArtifactExtractor.DataArtifactBlock? {
        currentItem?.dataBlock
    }

    /// 当前 artifact 的持久化键。要求:有会话、有最近一轮(回答已落盘)、围栏闭合。
    /// 流式进行中(turn 可能尚未 append / 文本来自 liveStates)不给键 → 不可编辑,避免错挂版本。
    private var persistenceKey: String? {
        guard !viewModel.isRunning,
              let conv = viewModel.selectedConversation,
              let turn = conv.turns.last,
              let item = currentItem, item.isClosed else { return nil }
        return ArtifactVersionStore.key(turnID: turn.id, blockID: item.versionBlockID)
    }

    private var canEdit: Bool { persistenceKey != nil }

    /// 当前查看的版本(nil = 无历史 → 直接用消息里的原始 source)。
    private var effectiveVersion: ArtifactVersion? {
        if let id = selectedVersionID, let v = versions.first(where: { $0.id == id }) { return v }
        return versions.last
    }

    /// 展示 / 编辑的基准源码:有版本历史用版本,否则用消息原文。
    private var baseSource: String? {
        effectiveVersion?.source ?? currentItem?.source
    }

    /// WebView 身份键:换会话 / 换来源 / 换 artifact / 换版本 / 新一轮回答时重建底层 WKWebView；
    /// Mermaid 在流式闭合前后保持同一键以复用 3.2MB JS 壳页面，消除白闪。
    private var webViewKey: String {
        let convID = viewModel.selectedConversationID?.uuidString ?? "-"
        let turnCount = viewModel.selectedConversation?.turns.count ?? 0
        let srcID = selectedSourceID ?? "-"
        let sel = currentItem.map { String($0.versionBlockID) } ?? "-1"
        let isMermaid = currentBlock?.kind == .mermaid
        let closedPart = isMermaid ? "mmd" : String(currentItem?.isClosed ?? false)
        let ver = selectedVersionID?.uuidString ?? "latest\(versions.count)"
        return "\(convID)|\(turnCount)|\(srcID)|\(sel)|\(closedPart)|\(ver)"
    }

    /// `onChange` 用轻量 token 触发，覆盖全部流式模型及最近一轮所有模型/主席综合回复的字数变化。
    private var sourceToken: SourceToken {
        let convID = viewModel.selectedConversationID
        if !viewModel.liveStates.isEmpty {
            var total = 0
            var count = 0
            for state in viewModel.liveStates.values where !state.text.isEmpty {
                total += state.charCount
                count += 1
            }
            if count > 0 {
                return SourceToken(
                    conversationID: convID,
                    turnID: nil,
                    selectedSourceID: selectedSourceID,
                    totalCharCount: total,
                    sourceCount: count,
                    isRunning: viewModel.isRunning
                )
            }
        }
        if let turn = viewModel.selectedConversation?.turns.last {
            var total = (turn.chairSummary?.utf16.count ?? 0) + (turn.synthesizedConclusion?.text.utf16.count ?? 0)
            var count = (turn.chairSummary?.isEmpty == false ? 1 : 0) + (turn.synthesizedConclusion?.text.isEmpty == false ? 1 : 0)
            for value in turn.responses.values where !value.isEmpty {
                total += value.utf16.count
                count += 1
            }
            return SourceToken(
                conversationID: convID,
                turnID: turn.id,
                selectedSourceID: selectedSourceID,
                totalCharCount: total,
                sourceCount: count,
                isRunning: viewModel.isRunning
            )
        }
        return SourceToken(
            conversationID: convID,
            turnID: nil,
            selectedSourceID: selectedSourceID,
            totalCharCount: 0,
            sourceCount: 0,
            isRunning: viewModel.isRunning
        )
    }

    private func refresh(force: Bool) {
        lastRefreshAt = Date()
        let candidates = ArtifactSourceCandidate.candidates(from: viewModel)
        let resolvedID = ArtifactSourceCandidate.resolveSelectedID(
            from: candidates,
            preferredID: selectedSourceID
        )
        let candidatesChanged = (candidates != sourceCandidates) || (resolvedID != selectedSourceID)
        if candidatesChanged {
            sourceCandidates = candidates
            selectedSourceID = resolvedID
        }
        let text = candidates.first(where: { $0.id == resolvedID })?.text ?? ""
        var hasher = Hasher()
        hasher.combine(resolvedID ?? "")
        hasher.combine(text)
        let hash = hasher.finalize()
        guard force || candidatesChanged || hash != lastSourceHash else {
            // 文本没变,但可编辑性可能翻转(流式刚结束:liveStates → turn.responses 文本相同,
            // 而 isRunning 已变 false)→ 轻量同步持久化键,否则面板会一直停在「不可编辑」。
            if persistenceKey != activeKey {
                syncArtifactState()
                rebuildHTML()
            }
            return
        }
        lastSourceHash = hash
        let extracted = ArtifactExtractor.extractAllArtifacts(text)
        var newItems: [CanvasItem] = []
        newItems.reserveCapacity(extracted.renderable.count + extracted.data.count)
        for block in extracted.renderable {
            newItems.append(CanvasItem(id: .web(block.id), ordinal: newItems.count, payload: .web(block)))
        }
        for dataBlock in extracted.data {
            newItems.append(CanvasItem(id: .data(dataBlock.id), ordinal: newItems.count, payload: .data(dataBlock)))
        }
        if newItems != items {
            items = newItems
            // 选中项失效时默认选最后一个(最新的 artifact)。
            if selectedItemID == nil || !newItems.contains(where: { $0.id == selectedItemID }) {
                selectedItemID = newItems.last?.id
            }
        }
        syncArtifactState()
        rebuildHTML()
    }

    /// 事件驱动节流:只有源文本真的变化时才抽取 artifact;空闲时不再靠 0.3s Timer 常驻唤醒主线程。
    private func scheduleRefresh(force: Bool) {
        if force {
            refreshTask?.cancel()
            refreshTask = nil
            refresh(force: true)
            return
        }

        let elapsed = Date().timeIntervalSince(lastRefreshAt)
        guard elapsed < Self.refreshInterval else {
            refreshTask?.cancel()
            refreshTask = nil
            refresh(force: false)
            return
        }
        guard refreshTask == nil else { return }

        let delay = Self.refreshInterval - elapsed
        refreshTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            refresh(force: false)
            refreshTask = nil
        }
    }

    /// 让编辑 / 版本状态跟上「当前指向的 artifact」:
    /// - 换 artifact(键变了)→ 重新加载版本历史、重置草稿;
    /// - 同一 artifact 且无未保存改动 → 草稿跟随基准源(流式增长时同步)。
    /// 有未保存改动时**绝不**覆盖草稿(tick 不会冲掉正在输入的内容)。
    private func syncArtifactState() {
        let newKey = persistenceKey
        if newKey != activeKey {
            activeKey = newKey
            selectedVersionID = nil
            reviseError = nil
            runtimeError = nil
            if let key = newKey, let convID = viewModel.selectedConversationID {
                versions = ArtifactVersionStore.versions(conversationID: convID, key: key)
            } else {
                versions = []
            }
            draft = baseSource ?? ""
            draftDirty = false
        } else if !draftDirty {
            let base = baseSource ?? ""
            if draft != base { draft = base }
        }
    }

    /// 源码编辑的防抖重渲染(~0.5s):连续输入只触发最后一次 HTML 重建,
    /// 避免每个按键都重建整页文档(CPU 不变量,参考 0.21.1 输入框卡死修复)。
    private func scheduleRender() {
        renderDebounce?.cancel()
        renderDebounce = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            rebuildHTML()
        }
    }

    private func rebuildHTML() {
        guard let block = currentBlock else {
            renderedHTML = ""
            activeMermaidSource = nil
            return
        }
        let src = draftDirty ? draft : (baseSource ?? block.source)
        if block.kind == .mermaid, ArtifactHTMLBuilder.mermaidJS != nil {
            activeMermaidSource = src
            renderedHTML = ""
            return
        }
        activeMermaidSource = nil
        let effective = ArtifactBlock(id: block.id, kind: block.kind, source: src, isClosed: block.isClosed)
        renderedHTML = ArtifactHTMLBuilder.document(for: effective, dark: colorScheme == .dark)
    }

    // MARK: - 保存 / 还原 / AI 修改

    /// 把当前草稿保存为新版本(手动编辑)。首次保存自动补 v1(原始)。
    private func saveDraft() {
        guard draftDirty,
              let key = persistenceKey,
              let convID = viewModel.selectedConversationID,
              let item = currentItem else { return }
        ArtifactVersionStore.append(
            ArtifactVersion(origin: .manual, source: draft),
            conversationID: convID, key: key, originalSource: item.source
        )
        versions = ArtifactVersionStore.versions(conversationID: convID, key: key)
        selectedVersionID = nil
        draftDirty = false
        rebuildHTML()
    }

    /// 放弃未保存的草稿,回到当前版本。
    private func discardDraft() {
        renderDebounce?.cancel()
        draft = baseSource ?? ""
        draftDirty = false
        rebuildHTML()
    }

    /// 「让 AI 修改」:当前 artifact 全文 + 修改要求(+ 可选重点片段)发给当前会话的模型,
    /// 要求返回完整修改后代码(单代码块),解析后作为新版本替换渲染。**不进**主对话流。
    private func sendAIRevision() {
        let instruction = aiInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instruction.isEmpty, !isRevising,
              let key = persistenceKey,
              let convID = viewModel.selectedConversationID,
              let block = currentBlock else { return }
        let kind = block.kind
        let source = draftDirty ? draft : (baseSource ?? block.source)
        let focus = showFocusField ? aiFocus : nil
        isRevising = true
        reviseError = nil
        runtimeError = nil
        Task { @MainActor in
            defer { isRevising = false }
            do {
                let reply = try await viewModel.runArtifactRevision(
                    prompt: ArtifactExtractor.revisionPrompt(
                        source: source, kind: kind, instruction: instruction, focus: focus),
                    systemPrompt: ArtifactExtractor.revisionSystemPrompt(for: kind)
                )
                guard let revised = ArtifactExtractor.revisedSource(fromReply: reply, kind: kind),
                      !revised.isEmpty else {
                    throw ArtifactRevisionError.emptyReply
                }
                ArtifactVersionStore.append(
                    ArtifactVersion(origin: .ai, source: revised),
                    conversationID: convID, key: key, originalSource: block.source
                )
                versions = ArtifactVersionStore.versions(conversationID: convID, key: key)
                selectedVersionID = nil
                draft = revised
                draftDirty = false
                aiInstruction = ""
                aiFocus = ""
                showFocusField = false
                rebuildHTML()
            } catch {
                reviseError = error.localizedDescription
            }
        }
    }
}

// MARK: - 发布到 GitHub Pages

/// 发布 sheet 的输入快照(按下按钮那一刻的 HTML / slug,不随面板继续流式变化)。
struct ArtifactPublishPayload: Identifiable {
    let id = UUID()
    /// 自包含 HTML(发布产物)。
    let html: String
    /// 默认文件名 slug(上次发布的 slug 或标题拼音化)。
    let defaultSlug: String
    /// artifact 持久化键(用于记忆 slug;流式中 / 无会话时为 nil,不记忆)。
    let artifactKey: String?
    /// 该 artifact 上次发布用的 slug(nil = 首次发布)。
    let previousSlug: String?
}

/// 轻量确认 sheet:展示目标仓库(自动建/复用公开仓库 `kown-pages`)+ 可改的文件名 slug,
/// 发布成功后给出页面链接(复制 / 浏览器打开),并按需提示 Pages 首次启用要等几分钟。
struct ArtifactPublishSheet: View {
    let payload: ArtifactPublishPayload
    @Environment(\.dismiss) private var dismiss

    @State private var slug: String
    @State private var isPublishing = false
    @State private var errorMessage: String?
    @State private var result: GitHubPagesPublisher.Result?
    @State private var copied = false

    private let tint = ConversationMode.direct.kownTint
    private let warmTint = Color(red: 0.95, green: 0.49, blue: 0.16)

    init(payload: ArtifactPublishPayload) {
        self.payload = payload
        _slug = State(initialValue: payload.defaultSlug)
    }

    var body: some View {
        ZStack {
            publishBackground
            VStack(spacing: 0) {
                publishHeader
                Rectangle()
                    .fill(Color.primary.opacity(0.07))
                    .frame(height: 1)
                Group {
                    if let result {
                        successView(result)
                    } else {
                        formView
                    }
                }
                .padding(18)
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, idealWidth: 540)
        #else
        .presentationDetents([.medium, .large])
        #endif
    }

    private var publishBackground: some View {
        ZStack {
            Color.platformWindowBackground
            RadialGradient(colors: [tint.opacity(0.16), Color.clear], center: .topLeading, startRadius: 30, endRadius: 360)
            RadialGradient(colors: [warmTint.opacity(0.11), Color.clear], center: .bottomTrailing, startRadius: 40, endRadius: 380)
        }
        .ignoresSafeArea()
    }

    private var publishHeader: some View {
        HStack(alignment: .top, spacing: 13) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LinearGradient(colors: [tint, warmTint.opacity(0.88)], startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "globe")
                    .font(.system(size: 20, weight: .black))
                    .foregroundStyle(.white)
            }
            .frame(width: 46, height: 46)
            .shadow(color: tint.opacity(0.20), radius: 14, x: 0, y: 7)

            VStack(alignment: .leading, spacing: 5) {
                Text("发布到 GitHub Pages")
                    .font(.headline.weight(.bold))
                Text("生成公开网页链接,方便把交付物或 artifact 发给别人查看。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .black))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .background(.regularMaterial, in: Circle())
                    .overlay { Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1) }
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("关闭发布面板")
        }
        .padding(18)
    }

    // MARK: 表单

    private var formView: some View {
        VStack(alignment: .leading, spacing: 14) {
            targetCard
            slugCard

            if let prev = payload.previousSlug, GitHubPagesPublisher.sanitizeSlug(slug) == prev {
                inlineNotice(
                    "此内容之前发布过,本次将覆盖更新同一页面。",
                    systemImage: "arrow.triangle.2.circlepath",
                    tint: tint
                )
            }

            if let errorMessage {
                inlineNotice(errorMessage, systemImage: "exclamationmark.triangle.fill", tint: .red)
            }

            HStack(spacing: 10) {
                Spacer()
                Button("取消") { dismiss() }
                    .disabled(isPublishing)
                if isPublishing {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("发布中")
                            .font(.caption.weight(.bold))
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .background(tint.opacity(0.10), in: Capsule(style: .continuous))
                } else {
                    Button {
                        publish()
                    } label: {
                        Label("发布", systemImage: "paperplane.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(GitHubPagesPublisher.sanitizeSlug(slug).isEmpty)
                }
            }
        }
    }

    private var targetCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("发布目标")
                .font(.caption.weight(.black))
                .tracking(0.5)
                .foregroundStyle(.secondary)
            infoRow("仓库", value: "\(GitHubPagesPublisher.repoName) · 自动创建或复用", systemImage: "tray.full", tint: tint)
            infoRow("可见性", value: "公开页面,任何拿到链接的人都能访问", systemImage: "exclamationmark.triangle", tint: warmTint)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(tint.opacity(0.14), lineWidth: 1)
        }
    }

    private var slugCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("页面文件名")
                .font(.caption.weight(.black))
                .tracking(0.5)
                .foregroundStyle(.secondary)
            HStack(spacing: 0) {
                TextField("文件名", text: $slug)
                    .textFieldStyle(.plain)
                    .font(.system(.callout, design: .monospaced))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                Text(".html")
                    .font(.system(.callout, design: .monospaced).weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.trailing, 12)
            }
            .background(Color.platformTextBackground.opacity(0.74), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
            }

            Label("pages/\(GitHubPagesPublisher.sanitizeSlug(slug)).html", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.platformControlBackground.opacity(0.40), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        }
    }

    // MARK: 成功

    private func successView(_ result: GitHubPagesPublisher.Result) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Label(result.isUpdate ? "已更新页面" : "已发布页面", systemImage: "checkmark.circle.fill")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.green)
                Text(result.isUpdate ? "链接保持不变,内容已经覆盖更新。" : "页面链接已生成,可以复制或直接打开检查。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.green.opacity(0.09), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.green.opacity(0.18), lineWidth: 1)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("页面链接")
                    .font(.caption.weight(.black))
                    .foregroundStyle(.secondary)
                Text(result.pageURL)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .lineLimit(3)
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.platformTextBackground.opacity(0.78), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                    }
            }

            resultNotice(result)

            HStack(spacing: 10) {
                Button {
                    Platform.copyText(result.pageURL)
                    copied = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.4))
                        copied = false
                    }
                } label: {
                    Label(copied ? "已复制" : "复制链接", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                Button {
                    if let url = URL(string: result.pageURL) { Platform.open(url) }
                } label: {
                    Label("打开", systemImage: "safari")
                }
                Spacer()
                Button("完成") { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    @ViewBuilder
    private func resultNotice(_ result: GitHubPagesPublisher.Result) -> some View {
        if result.pagesJustEnabled {
            inlineNotice("Pages 站点刚开启,页面可能要等几分钟才能访问。", systemImage: "clock", tint: tint)
        } else if result.needsManualPagesSetup {
            inlineNotice("未能自动开启 Pages:请到仓库 Settings → Pages 选择默认分支开启一次。", systemImage: "exclamationmark.triangle", tint: warmTint)
        } else if result.isUpdate {
            inlineNotice("CDN 缓存可能延迟几分钟,链接不变。", systemImage: "info.circle", tint: tint)
        }
    }

    private func infoRow(_ title: String, value: String, systemImage: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: systemImage)
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.caption.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func inlineNotice(_ text: String, systemImage: String, tint: Color) -> some View {
        Label(text, systemImage: systemImage)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(tint.opacity(0.17), lineWidth: 1)
            }
    }

    // MARK: 动作

    private func publish() {
        let cleaned = GitHubPagesPublisher.sanitizeSlug(slug)
        guard !cleaned.isEmpty else {
            errorMessage = "文件名不能为空(只能用字母、数字、连字符)"
            return
        }
        slug = cleaned
        guard let token = GitHubAuth.token() else {
            errorMessage = GitHubError.notConnected.localizedDescription
            return
        }
        isPublishing = true
        errorMessage = nil
        Task { @MainActor in
            defer { isPublishing = false }
            do {
                let r = try await GitHubPagesPublisher(token: token).publish(slug: cleaned, html: payload.html)
                result = r
                if let key = payload.artifactKey {
                    ArtifactPublishMemory.remember(slug: cleaned, for: key)
                }
            } catch {
                errorMessage = GitHubPagesPublisher.friendlyMessage(for: error)
            }
        }
    }
}
