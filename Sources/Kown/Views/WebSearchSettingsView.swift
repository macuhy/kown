import SwiftUI

struct WebSearchSettingsView: View {
    @Bindable var viewModel: AppViewModel

    @State private var apiKey: String = ""
    @State private var keyDirty: Bool = false
    @State private var lastError: String?
    @State private var lastSuccess: String?
    @State private var testing: Bool = false
    /// 供切换引擎后刷新当前引擎是否已保存 Key 的 UI 状态。
    @State private var keyRevision: Int = 0

    private let tint = Color(red: 0.16, green: 0.48, blue: 0.94)
    private let secondaryTint = Color(red: 0.08, green: 0.70, blue: 0.78)

    private var activeEngine: WebSearchEngine {
        viewModel.webSearchConfig.engine
    }

    private var activeEngineHasKey: Bool {
        _ = keyRevision
        return WebSearchKey.hasKey(for: activeEngine)
    }

    private var activeEngineReady: Bool {
        _ = keyRevision
        return WebSearchKey.isEngineReady(activeEngine, config: viewModel.webSearchConfig)
    }

    var body: some View {
        #if os(iOS)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                heroCard
                engineCard
                configCard
                keyCard
                statusBar
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(mobileSettingsBackground.ignoresSafeArea())
        .scrollIndicators(.hidden)
        #else
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                heroCard
                engineCard
                configCard
                keyCard
                statusBar
            }
            .padding(24)
            .frame(maxWidth: 860, alignment: .topLeading)
        }
        #endif
    }

    @ViewBuilder
    private var heroCard: some View {
        #if os(iOS)
        mobileHeroCard
        #else
        let enabled = viewModel.webSearchConfig.enabled
        let ready = WebSearchKey.isReady(config: viewModel.webSearchConfig)
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 16) {
                iconTile("globe", tint: tint, secondary: secondaryTint)
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 8) {
                        Text("Web Search · \(activeEngine.shortName)")
                            .font(.system(.title2, design: .rounded).weight(.bold))
                        statusBadge(enabled ? "已启用" : "未启用",
                                    icon: enabled ? "checkmark.seal.fill" : "power",
                                    color: enabled ? .green : .secondary)
                    }
                    Text("支持 Firecrawl、Tavily、Exa、Brave Search 与自建免费 SearXNG，并支持主备自动故障回退。开启联网后同时暴露 `web_search` 与 `fetch_url` 网页精读工具（内置私网 SSRF 拦截与本机 HTML→Markdown 降级）。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                statusBadge(ready ? (activeEngine.requiresAPIKey ? "凭证就绪" : "零 Key 就绪") : "等待配置",
                            icon: ready ? "checkmark.shield.fill" : "key.slash",
                            color: ready ? .green : .orange)
            }

            BalancedMetricLayout(minimumItemWidth: 150, spacing: 12) {
                metricTile(title: "主引擎",
                           value: activeEngine.shortName,
                           detail: shortBaseURL,
                           icon: activeEngine.symbol,
                           color: tint)
                metricTile(title: "故障回退",
                           value: viewModel.webSearchConfig.fallbackEngine?.shortName ?? "未启用",
                           detail: "主引擎报错时自动切换",
                           icon: "arrow.triangle.branch",
                           color: secondaryTint)
                metricTile(title: "结果上限",
                           value: "\(viewModel.webSearchConfig.resultLimit) 条",
                           detail: viewModel.alwaysEnableWebSearch ? "新会话默认点亮 🌐" : "手动开关 🌐",
                           icon: "number.circle.fill",
                           color: viewModel.alwaysEnableWebSearch ? .orange : .secondary)
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(heroBackground)
        .overlay {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(tint.opacity(0.22), lineWidth: 1)
        }
        .shadow(color: tint.opacity(0.09), radius: 22, x: 0, y: 12)
        #endif
    }

    #if os(iOS)
    private var mobileHeroCard: some View {
        let enabled = viewModel.webSearchConfig.enabled
        let ready = WebSearchKey.isReady(config: viewModel.webSearchConfig)
        return VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .center, spacing: 10) {
                compactIconTile("globe", tint: tint, secondary: secondaryTint)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Web Search")
                        .font(.headline.weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text("\(activeEngine.shortName) · web_search + fetch_url")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                statusBadge(enabled ? "已启用" : "未启用",
                            icon: enabled ? "checkmark.seal.fill" : "power",
                            color: enabled ? .green : .secondary)
            }

            Text("支持多搜索引擎与主备故障回退，并附带 `fetch_url` 网页精读能力。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 7) {
                compactMetricRow(title: "主引擎",
                                 value: activeEngine.shortName,
                                 detail: shortBaseURL,
                                 icon: activeEngine.symbol,
                                 color: tint)
                compactMetricRow(title: "故障回退",
                                 value: viewModel.webSearchConfig.fallbackEngine?.shortName ?? "未启用",
                                 detail: "主引擎失败自动切备用",
                                 icon: "arrow.triangle.branch",
                                 color: secondaryTint)
                compactMetricRow(title: "结果上限",
                                 value: "\(viewModel.webSearchConfig.resultLimit)",
                                 detail: "建议 5-15 条",
                                 icon: "number.circle.fill",
                                 color: .orange)
            }

            statusBadge(ready ? "已就绪" : "等待配置",
                        icon: ready ? "checkmark.shield.fill" : "key.slash",
                        color: ready ? .green : .orange)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(heroBackground)
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(tint.opacity(0.20), lineWidth: 1)
        }
        .shadow(color: tint.opacity(0.06), radius: 12, x: 0, y: 7)
    }
    #endif

    // MARK: - 多搜索引擎切换与故障回退卡片

    private var engineCard: some View {
        cardShell(tint: tint) {
            VStack(alignment: .leading, spacing: 14) {
                sectionHeader("搜索引擎与故障回退", subtitle: "自由切换主引擎，并可配置一台备用引擎在主引擎限流/报错时自动接管。", icon: "network", color: tint)

                fieldRow(title: "主搜索引擎", detail: activeEngine.requiresAPIKey ? "需要对应引擎 API Key" : "自建免 Key 免费使用") {
                    Picker("主搜索引擎", selection: Binding(
                        get: { viewModel.webSearchConfig.engine },
                        set: { newEngine in
                            viewModel.webSearchConfig.engine = newEngine
                            if viewModel.webSearchConfig.fallbackEngine == newEngine {
                                viewModel.webSearchConfig.fallbackEngine = nil
                            }
                            viewModel.saveWebSearchConfig()
                            viewModel.refreshHasWebSearchKey()
                            apiKey = ""
                            keyDirty = false
                            keyRevision += 1
                            lastError = nil
                            lastSuccess = nil
                        }
                    )) {
                        ForEach(WebSearchEngine.allCases) { eng in
                            Label(eng.displayName, systemImage: eng.symbol).tag(eng)
                        }
                    }
                    #if os(macOS)
                    .pickerStyle(.menu)
                    #endif
                }

                fieldRow(title: "备用引擎（故障回退）", detail: "主引擎超时/429/5xx 时自动切到此引擎") {
                    Picker("备用引擎", selection: Binding<WebSearchEngine?>(
                        get: { viewModel.webSearchConfig.fallbackEngine },
                        set: { newFallback in
                            viewModel.webSearchConfig.fallbackEngine = newFallback
                            viewModel.saveWebSearchConfig()
                            viewModel.refreshHasWebSearchKey()
                            keyRevision += 1
                        }
                    )) {
                        Text("不启用回退").tag(WebSearchEngine?.none)
                        ForEach(WebSearchEngine.allCases.filter { $0 != activeEngine }) { eng in
                            let readyMark = WebSearchKey.isEngineReady(eng, config: viewModel.webSearchConfig) ? " ✓" : ""
                            Text("\(eng.displayName)\(readyMark)").tag(WebSearchEngine?.some(eng))
                        }
                    }
                    #if os(macOS)
                    .pickerStyle(.menu)
                    #endif
                }
            }
        }
    }

    private var configCard: some View {
        cardShell(tint: tint) {
            VStack(alignment: .leading, spacing: 16) {
                sectionHeader("搜索行为", subtitle: "控制工具是否可用，以及新会话是否默认打开联网搜索与 fetch_url 精读。", icon: "slider.horizontal.3", color: tint)

                Toggle(isOn: Binding(
                    get: { viewModel.webSearchConfig.enabled },
                    set: {
                        viewModel.webSearchConfig.enabled = $0
                        viewModel.saveWebSearchConfig()
                        viewModel.refreshHasWebSearchKey()
                    }
                )) {
                    toggleText(title: "启用 Web Search + fetch_url",
                               detail: viewModel.webSearchConfig.enabled
                                   ? "输入栏中的 🌐 会同时暴露 web_search（多引擎）与 fetch_url（网页精读）。"
                                   : "关闭后输入栏不会启用联网搜索工具。")
                }
                .toggleStyle(.switch)

                Divider().opacity(0.55)

                Toggle(isOn: Binding(
                    get: { viewModel.alwaysEnableWebSearch },
                    set: { viewModel.alwaysEnableWebSearch = $0 }
                )) {
                    toggleText(title: "新会话默认开启网络搜索",
                               detail: "启动 / 切换会话时自动点亮 🌐，无需每次手动开。手动关只对当次有效。")
                }
                .toggleStyle(.switch)
                .disabled(!viewModel.canEnableWebSearch)

                VStack(alignment: .leading, spacing: 14) {
                    fieldRow(title: "\(activeEngine.shortName) Base URL", detail: "默认 \(activeEngine.defaultBaseURL)") {
                        TextField(activeEngine.defaultBaseURL, text: Binding(
                            get: { viewModel.webSearchConfig.resolvedBaseURL(for: activeEngine) },
                            set: {
                                viewModel.webSearchConfig.setBaseURL($0, for: activeEngine)
                                viewModel.saveWebSearchConfig()
                                viewModel.refreshHasWebSearchKey()
                            }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(.callout.monospaced())
                        .onSubmit {
                            viewModel.saveWebSearchConfig()
                            viewModel.refreshHasWebSearchKey()
                        }
                    }

                    fieldRow(title: "Result Limit", detail: "每次检索返回条数（建议 5-15 条）。") {
                        HStack(spacing: 10) {
                            Stepper(value: Binding(
                                get: { viewModel.webSearchConfig.resultLimit },
                                set: {
                                    viewModel.webSearchConfig.resultLimit = max(1, min($0, 50))
                                    viewModel.saveWebSearchConfig()
                                }
                            ), in: 1...50) {
                                Text("\(viewModel.webSearchConfig.resultLimit) 条")
                                    .font(.callout.weight(.semibold))
                                    .monospacedDigit()
                                    .frame(minWidth: 58, alignment: .leading)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
        }
    }

    private var keyCard: some View {
        cardShell(tint: secondaryTint) {
            VStack(alignment: .leading, spacing: 15) {
                HStack(alignment: .center, spacing: 10) {
                    sectionHeader(
                        "\(activeEngine.shortName) API Key",
                        subtitle: activeEngine.requiresAPIKey
                            ? "各引擎 Key 独立存放在本机 secret store；留空保存不会覆盖已保存的 Key。"
                            : "SearXNG 默认无需 API Key；若你的自建实例配置了 Bearer 鉴权可在此填写。",
                        icon: "key.fill",
                        color: secondaryTint
                    )
                    Spacer(minLength: 0)
                    if activeEngineHasKey && !keyDirty && apiKey.isEmpty {
                        statusBadge("已保存", icon: "checkmark.circle.fill", color: .green)
                    } else if !activeEngine.requiresAPIKey && activeEngineReady {
                        statusBadge("免 Key 可用", icon: "checkmark.seal.fill", color: .green)
                    }
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        keyField
                        keyButtons
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        keyField
                        keyButtons
                    }
                }

                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(secondaryTint)
                        .padding(.top, 1)
                    Text(activeEngine.keyHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var keyField: some View {
        SecureField(
            activeEngineHasKey ? "已保存 (留空表示不变)" : activeEngine.keyPlaceholder,
            text: $apiKey
        )
        .textFieldStyle(.roundedBorder)
        .onChange(of: apiKey) { _, newValue in keyDirty = !newValue.isEmpty }
    }

    private var keyButtons: some View {
        #if os(iOS)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                saveKeyButton
                testKeyButton
                clearKeyButton
            }
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    saveKeyButton
                    testKeyButton
                }
                clearKeyButton
            }
        }
        #else
        HStack(spacing: 8) {
            saveKeyButton
            testKeyButton
            clearKeyButton
        }
        .fixedSize(horizontal: true, vertical: false)
        #endif
    }

    private var saveKeyButton: some View {
        Button {
            saveKey()
        } label: {
            Label("保存", systemImage: "key.fill")
        }
        .controlSize(.small)
        .buttonStyle(.borderedProminent)
        .disabled(apiKey.isEmpty || !keyDirty)
    }

    private var testKeyButton: some View {
        Button {
            runTest()
        } label: {
            if testing {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("测试中")
                }
            } else {
                Label("测试连通", systemImage: "bolt.horizontal.circle")
            }
        }
        .controlSize(.small)
        .buttonStyle(.bordered)
        .disabled(!canTest)
    }

    @ViewBuilder
    private var clearKeyButton: some View {
        if activeEngineHasKey {
            Button(role: .destructive) {
                if activeEngine == .firecrawl {
                    viewModel.clearWebSearchKey()
                } else {
                    WebSearchKey.delete(for: activeEngine)
                }
                viewModel.refreshHasWebSearchKey()
                keyRevision += 1
                apiKey = ""
                keyDirty = false
                flash(success: "\(activeEngine.shortName) Key 已清除")
            } label: {
                Label("清除", systemImage: "trash")
            }
            .controlSize(.small)
            .buttonStyle(.bordered)
            .help("清除当前引擎已保存的 Key")
        }
    }

    @ViewBuilder
    private var statusBar: some View {
        if let err = lastError {
            messageBanner(err, icon: "exclamationmark.triangle.fill", color: .red)
        } else if let ok = lastSuccess {
            messageBanner(ok, icon: "checkmark.circle.fill", color: .green)
        }
    }

    // MARK: - Styling helpers

    #if os(iOS)
    private var mobileSettingsBackground: some View {
        ZStack {
            Color.platformWindowBackground
            RadialGradient(
                colors: [tint.opacity(0.13), Color.clear],
                center: .topLeading,
                startRadius: 0,
                endRadius: 420
            )
            RadialGradient(
                colors: [secondaryTint.opacity(0.10), Color.clear],
                center: .bottomTrailing,
                startRadius: 40,
                endRadius: 520
            )
        }
    }
    #endif

    private var shortBaseURL: String {
        let raw = viewModel.webSearchConfig.resolvedBaseURL(for: activeEngine)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return "未设置" }
        return raw
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
    }

    private var heroBackground: some View {
        ZStack {
            RoundedRectangle(cornerRadius: heroCornerRadius, style: .continuous)
                .fill(.regularMaterial)
            RoundedRectangle(cornerRadius: heroCornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [tint.opacity(0.16), secondaryTint.opacity(0.10), Color.clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        }
    }

    private var heroCornerRadius: CGFloat {
        #if os(iOS)
        return 20
        #else
        return 28
        #endif
    }

    #if os(iOS)
    private func compactIconTile(_ symbol: String, tint: Color, secondary: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [tint.opacity(0.95), secondary.opacity(0.82)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: 42, height: 42)
    }
    #endif

    private func iconTile(_ symbol: String, tint: Color, secondary: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [tint.opacity(0.95), secondary.opacity(0.82)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: 58, height: 58)
        .shadow(color: tint.opacity(0.20), radius: 14, x: 0, y: 8)
    }

    private func sectionHeader(_ title: String, subtitle: String, icon: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(color)
                .frame(width: 28, height: 28)
                .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func compactMetricRow(title: String, value: String, detail: String, icon: String, color: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(color)
                .frame(width: 25, height: 25)
                .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(value)
                .font(.subheadline.weight(.bold))
                .lineLimit(1)
                .truncationMode(.middle)
                .minimumScaleFactor(0.72)
                .monospacedDigit()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(color.opacity(0.14), lineWidth: 1)
        }
    }

    private func toggleText(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.body.weight(.semibold))
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func fieldRow<Content: View>(title: String, detail: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.trailing)
            }
            content()
        }
        .padding(12)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func metricTile(title: String, value: String, detail: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(color)
                Text(title)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            Text(value)
                .font(.system(.title3, design: .rounded).weight(.bold))
                .lineLimit(1)
                .truncationMode(.middle)
                .minimumScaleFactor(0.72)
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(2)
        }
        .padding(13)
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(color.opacity(0.18), lineWidth: 1)
        }
    }

    private func statusBadge(_ text: String, icon: String, color: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.caption.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(color.opacity(0.12), in: Capsule())
            .overlay {
                Capsule().strokeBorder(color.opacity(0.18), lineWidth: 1)
            }
            .fixedSize()
    }

    private func messageBanner(_ text: String, icon: String, color: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.callout.weight(.semibold))
            .foregroundStyle(color)
            .textSelection(.enabled)
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color.opacity(0.11), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(color.opacity(0.18), lineWidth: 1)
            }
    }

    @ViewBuilder
    private func cardShell<Content: View>(tint: Color, @ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(cardPadding)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                        .fill(.regularMaterial)
                    RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [tint.opacity(0.08), Color.clear],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
            )
            .overlay {
                RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                    .strokeBorder(tint.opacity(0.16), lineWidth: 1)
            }
    }

    private var cardPadding: CGFloat {
        #if os(iOS)
        return 14
        #else
        return 18
        #endif
    }

    private var cardCornerRadius: CGFloat {
        #if os(iOS)
        return 18
        #else
        return 22
        #endif
    }

    // MARK: - Actions

    private var canTest: Bool {
        guard !testing else { return false }
        if !activeEngine.requiresAPIKey {
            return !viewModel.webSearchConfig.resolvedBaseURL(for: activeEngine).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return !apiKey.isEmpty || activeEngineHasKey
    }

    private func saveKey() {
        do {
            if activeEngine == .firecrawl {
                try viewModel.setWebSearchKey(apiKey)
            } else {
                try WebSearchKey.save(apiKey, for: activeEngine)
                viewModel.refreshHasWebSearchKey()
            }
            keyRevision += 1
            apiKey = ""
            keyDirty = false
            flash(success: "\(activeEngine.shortName) Key 已保存")
        } catch {
            flash(error: "保存失败: \(error.localizedDescription)")
        }
    }

    private func runTest() {
        lastError = nil
        lastSuccess = nil
        testing = true

        let engine = activeEngine
        do {
            if !apiKey.isEmpty {
                if engine == .firecrawl {
                    try viewModel.setWebSearchKey(apiKey)
                } else {
                    try WebSearchKey.save(apiKey, for: engine)
                    viewModel.refreshHasWebSearchKey()
                }
                keyRevision += 1
                apiKey = ""
                keyDirty = false
            }
        } catch {
            testing = false
            flash(error: "保存 Key 失败: \(error.localizedDescription)")
            return
        }

        let cfg = viewModel.webSearchConfig
        let keys = WebSearchKey.loadAllKeys()
        Task { @MainActor in
            do {
                let client = MultiSearchClient(config: cfg, apiKeys: keys)
                let hits = try await client.searchSingle(engine: engine, query: "hello world", limit: 1)
                if let first = hits.first {
                    flash(success: "\(engine.shortName) 连接成功 · \"\(first.title.prefix(48))\"")
                } else {
                    flash(success: "\(engine.shortName) 连接成功 · 0 条结果")
                }
            } catch {
                flash(error: error.localizedDescription)
            }
            testing = false
        }
    }

    private func flash(success: String) { lastSuccess = success; lastError = nil }
    private func flash(error: String)   { lastError = error; lastSuccess = nil }
}
