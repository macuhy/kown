import SwiftUI
import PDFKit
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - 后台异步 PDF 加载与导入工具（消除主线程同步磁盘 I/O）

/// 将后台线程构造完成的只读 `PDFDocument` 安全移交回主线程视图缓存（移交后后台不再持有引用）。
struct DuoLoadedPDFDocument: @unchecked Sendable {
    let url: URL
    let document: PDFDocument?
    let pageCount: Int
    let isLocked: Bool
}

/// 后台导入并解析完成的 PDF 结果。
struct DuoImportedPDFResult: @unchecked Sendable {
    let target: DuoPDFDocumentTarget
    let document: PDFDocument?
    let isLocked: Bool
}

enum DuoPDFDocumentLoader {
    /// 在后台任务中加载并解析本地 PDF 文档，避免阻塞主线程。
    static func load(url: URL) async -> DuoLoadedPDFDocument {
        await Task.detached(priority: .userInitiated) {
            guard let doc = PDFDocument(url: url) else {
                return DuoLoadedPDFDocument(url: url, document: nil, pageCount: 0, isLocked: false)
            }
            return DuoLoadedPDFDocument(
                url: url,
                document: doc,
                pageCount: max(1, doc.pageCount),
                isLocked: doc.isLocked
            )
        }.value
    }

    /// 在后台任务中复制安全作用域 PDF 到应用临时工作台缓存目录并完成解析。
    static func importAndParse(from sourceURL: URL) async throws -> DuoImportedPDFResult {
        try await Task.detached(priority: .userInitiated) {
            let accessed = sourceURL.startAccessingSecurityScopedResource()
            defer {
                if accessed { sourceURL.stopAccessingSecurityScopedResource() }
            }

            let cacheDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("kown-pdf-workbench", isDirectory: true)
            try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
            let cachedURL = cacheDir.appendingPathComponent("\(UUID().uuidString)-\(sourceURL.lastPathComponent)")
            let data = try Data(contentsOf: sourceURL)
            try data.write(to: cachedURL, options: .atomic)

            guard let doc = PDFDocument(url: cachedURL) else {
                let fallback = DuoPDFDocumentTarget(title: sourceURL.lastPathComponent, url: cachedURL, totalPages: 1)
                return DuoImportedPDFResult(target: fallback, document: nil, isLocked: false)
            }
            let target = DuoPDFDocumentTarget(
                title: sourceURL.lastPathComponent,
                url: cachedURL,
                totalPages: max(1, doc.pageCount)
            )
            return DuoImportedPDFResult(target: target, document: doc, isLocked: doc.isLocked)
        }.value
    }
}

// MARK: - 跨平台 PDFKit.PDFView 封装

#if os(macOS)
/// 感知首次非零布局完成的 `PDFView` 子类，确保延迟跳页在 `bounds.width > 0` 后精确落地。
final class DuoLayoutAwarePDFView: PDFView {
    var onLayoutReady: ((CGSize) -> Void)?

    override func layout() {
        super.layout()
        onLayoutReady?(bounds.size)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        onLayoutReady?(bounds.size)
    }
}

/// macOS 端基于 `PDFKit.PDFView` 的原生 PDF 渲染视图：支持 1-based 精准跳页、手势缩放同步与选中文本回传。
struct PDFKitCanvasView: NSViewRepresentable {
    let url: URL
    var document: PDFDocument? = nil
    let targetPage: Int
    let zoomScale: CGFloat
    let autoScales: Bool
    var onDocumentLoaded: ((Int) -> Void)?
    var onPageChanged: ((Int) -> Void)?
    /// 选区变化：选中文本 + 选区真实所在页（1-based，来自 `currentSelection.pages.first`）。
    var onSelectionChanged: ((String, Int?) -> Void)?
    var onScaleChanged: ((CGFloat) -> Void)? = nil
    /// 递增即清空 PDFView 当前选区（引用插入后防连点重复）。
    var selectionClearToken: Int = 0
    /// 全文检索高亮选区列表（全部命中）。
    var highlightedSelections: [PDFSelection] = []
    /// 当前跳转定位的检索命中选区。
    var activeSearchSelection: PDFSelection? = nil
    /// 递增即同步刷新高亮并滚动至 `activeSearchSelection`。
    var searchHighlightToken: Int = 0

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onDocumentLoaded: onDocumentLoaded,
            onPageChanged: onPageChanged,
            onSelectionChanged: onSelectionChanged,
            onScaleChanged: onScaleChanged
        )
    }

    func makeNSView(context: Context) -> PDFView {
        let pdfView = DuoLayoutAwarePDFView()
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.displaysPageBreaks = true
        pdfView.autoScales = autoScales
        pdfView.backgroundColor = NSColor.controlBackgroundColor
        context.coordinator.attach(to: pdfView)
        pdfView.onLayoutReady = { [weak coordinator = context.coordinator] size in
            coordinator?.handleLayoutReady(size: size)
        }
        applyState(to: pdfView, coordinator: context.coordinator)
        return pdfView
    }

    func updateNSView(_ pdfView: PDFView, context: Context) {
        context.coordinator.onDocumentLoaded = onDocumentLoaded
        context.coordinator.onPageChanged = onPageChanged
        context.coordinator.onSelectionChanged = onSelectionChanged
        context.coordinator.onScaleChanged = onScaleChanged
        if context.coordinator.appliedSelectionClearToken != selectionClearToken {
            context.coordinator.appliedSelectionClearToken = selectionClearToken
            pdfView.clearSelection()
        }
        applyState(to: pdfView, coordinator: context.coordinator)
        context.coordinator.applySearchHighlight(
            selections: highlightedSelections,
            active: activeSearchSelection,
            token: searchHighlightToken,
            to: pdfView
        )
    }

    private func applyState(to pdfView: PDFView, coordinator: Coordinator) {
        coordinator.desiredAutoScales = autoScales
        coordinator.desiredZoomScale = zoomScale

        if coordinator.loadedURL != url || pdfView.document !== document {
            coordinator.loadedURL = url
            coordinator.lastAppliedPage = nil
            coordinator.pendingTargetPage = nil
            coordinator.hasAppliedInitialScale = false
            coordinator.withProgrammaticState {
                pdfView.document = document
                pdfView.highlightedSelections = nil
            }
            if let document {
                let total = max(1, document.pageCount)
                Task { @MainActor in
                    coordinator.onDocumentLoaded?(total)
                }
            }
        }

        coordinator.applyScale(to: pdfView, autoScales: autoScales, zoomScale: zoomScale)
        coordinator.applyTargetPage(targetPage, to: pdfView)
    }

    @MainActor
    final class Coordinator: NSObject {
        var loadedURL: URL?
        var lastAppliedPage: Int?
        var pendingTargetPage: Int?
        var desiredAutoScales: Bool = true
        var desiredZoomScale: CGFloat = 1.0
        var hasAppliedInitialScale: Bool = false
        var isApplyingProgrammaticState = false
        weak var pdfView: PDFView?
        var onDocumentLoaded: ((Int) -> Void)?
        var onPageChanged: ((Int) -> Void)?
        var onSelectionChanged: ((String, Int?) -> Void)?
        var onScaleChanged: ((CGFloat) -> Void)?
        var appliedSelectionClearToken: Int = 0
        var appliedSearchHighlightToken: Int = 0

        init(
            onDocumentLoaded: ((Int) -> Void)?,
            onPageChanged: ((Int) -> Void)?,
            onSelectionChanged: ((String, Int?) -> Void)?,
            onScaleChanged: ((CGFloat) -> Void)? = nil
        ) {
            self.onDocumentLoaded = onDocumentLoaded
            self.onPageChanged = onPageChanged
            self.onSelectionChanged = onSelectionChanged
            self.onScaleChanged = onScaleChanged
        }

        func attach(to view: PDFView) {
            pdfView = view
            let nc = NotificationCenter.default
            nc.addObserver(self, selector: #selector(handlePageChanged(_:)), name: .PDFViewPageChanged, object: view)
            nc.addObserver(self, selector: #selector(handleSelectionChanged(_:)), name: .PDFViewSelectionChanged, object: view)
            nc.addObserver(self, selector: #selector(handleScaleChanged(_:)), name: .PDFViewScaleChanged, object: view)
        }

        func withProgrammaticState(_ block: () -> Void) {
            let previous = isApplyingProgrammaticState
            isApplyingProgrammaticState = true
            defer { isApplyingProgrammaticState = previous }
            block()
        }

        func applyScale(to pdfView: PDFView, autoScales: Bool, zoomScale: CGFloat) {
            guard DuoPDFWorkbenchPolicy.canCommitInitialPageNavigation(boundsWidth: pdfView.bounds.width) else {
                return
            }
            hasAppliedInitialScale = true
            withProgrammaticState {
                if autoScales {
                    if !pdfView.autoScales {
                        pdfView.autoScales = true
                    }
                    let fit = pdfView.scaleFactorForSizeToFit
                    if fit.isFinite && fit > 0 && abs(pdfView.scaleFactor - fit) > DuoPDFWorkbenchPolicy.scaleSyncEpsilon {
                        pdfView.scaleFactor = fit
                    }
                } else {
                    if pdfView.autoScales {
                        pdfView.autoScales = false
                    }
                    let minScale = max(DuoPDFWorkbenchPolicy.minZoomScale, pdfView.minScaleFactor)
                    let maxScale = max(minScale, min(DuoPDFWorkbenchPolicy.maxZoomScale, pdfView.maxScaleFactor))
                    let targetScale = min(max(zoomScale, minScale), maxScale)
                    if targetScale.isFinite && abs(pdfView.scaleFactor - targetScale) > DuoPDFWorkbenchPolicy.scaleSyncEpsilon {
                        pdfView.scaleFactor = targetScale
                    }
                }
            }
        }

        func applySearchHighlight(
            selections: [PDFSelection],
            active: PDFSelection?,
            token: Int,
            to pdfView: PDFView
        ) {
            guard appliedSearchHighlightToken != token else { return }
            appliedSearchHighlightToken = token
            withProgrammaticState {
                pdfView.highlightedSelections = selections.isEmpty ? nil : selections
                if let active {
                    pdfView.go(to: active)
                    pdfView.setCurrentSelection(active, animate: true)
                    if let doc = pdfView.document, let page = active.pages.first {
                        let idx = doc.index(for: page)
                        if idx >= 0 && idx < doc.pageCount {
                            lastAppliedPage = idx + 1
                            pendingTargetPage = nil
                        }
                    }
                }
            }
        }

        func applyTargetPage(_ targetPage: Int, to pdfView: PDFView) {
            guard let doc = pdfView.document, doc.pageCount > 0 else { return }
            let clamped = DuoFoldEscalationPlanner.clampedPDFPage(targetPage, pageCount: doc.pageCount)

            // 视口尚未获得有效宽度时暂缓执行 `go(to:)` 与锁定 `lastAppliedPage`，防止折展恢复漂回第 1 页。
            guard DuoPDFWorkbenchPolicy.canCommitInitialPageNavigation(boundsWidth: pdfView.bounds.width) else {
                pendingTargetPage = clamped
                return
            }

            let currentIdx = pdfView.currentPage.map { doc.index(for: $0) + 1 }
            if lastAppliedPage != clamped && currentIdx != clamped,
               let page = doc.page(at: clamped - 1) {
                withProgrammaticState {
                    pdfView.go(to: page)
                    lastAppliedPage = clamped
                    pendingTargetPage = nil
                }
            } else if lastAppliedPage == nil {
                lastAppliedPage = clamped
                pendingTargetPage = nil
            }
        }

        func handleLayoutReady(size: CGSize) {
            guard DuoPDFWorkbenchPolicy.canCommitInitialPageNavigation(boundsWidth: size.width),
                  let view = pdfView else { return }
            if let pending = pendingTargetPage {
                applyScale(to: view, autoScales: desiredAutoScales, zoomScale: desiredZoomScale)
                applyTargetPage(pending, to: view)
            } else if !hasAppliedInitialScale {
                applyScale(to: view, autoScales: desiredAutoScales, zoomScale: desiredZoomScale)
            }
        }

        @objc private func handlePageChanged(_ note: Notification) {
            guard !isApplyingProgrammaticState,
                  pendingTargetPage == nil,
                  let view = pdfView,
                  DuoPDFWorkbenchPolicy.canCommitInitialPageNavigation(boundsWidth: view.bounds.width),
                  let doc = view.document,
                  let page = view.currentPage else { return }
            let oneBased = doc.index(for: page) + 1
            guard oneBased >= 1 else { return }
            lastAppliedPage = oneBased
            Task { @MainActor [weak self] in
                self?.onPageChanged?(oneBased)
            }
        }

        @objc private func handleSelectionChanged(_ note: Notification) {
            guard let view = pdfView else { return }
            let selection = view.currentSelection
            let selected = selection?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            // 选区页码取选区真实所在页，而非当前视口滚到的页。
            let selectionPage: Int? = {
                guard let doc = view.document, let first = selection?.pages.first else { return nil }
                let index = doc.index(for: first)
                return index >= 0 && index < doc.pageCount ? index + 1 : nil
            }()
            Task { @MainActor [weak self] in
                self?.onSelectionChanged?(selected, selectionPage)
            }
        }

        @objc private func handleScaleChanged(_ note: Notification) {
            guard !isApplyingProgrammaticState,
                  let view = pdfView,
                  DuoPDFWorkbenchPolicy.canCommitInitialPageNavigation(boundsWidth: view.bounds.width) else { return }
            let reported = view.scaleFactor
            guard DuoPDFWorkbenchPolicy.shouldTreatScaleNotificationAsUserGesture(
                reportedScale: reported,
                scaleFactorForSizeToFit: view.scaleFactorForSizeToFit,
                isCurrentlyAutoScaling: desiredAutoScales
            ) else { return }

            let clamped = DuoPDFWorkbenchPolicy.clampedZoomScale(reported)
            guard desiredAutoScales || abs(clamped - desiredZoomScale) > 0.005 else { return }
            desiredAutoScales = false
            desiredZoomScale = clamped
            Task { @MainActor [weak self] in
                self?.onScaleChanged?(clamped)
            }
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }
    }
}
#else
/// 感知首次非零布局完成的 `PDFView` 子类，确保延迟跳页在 `bounds.width > 0` 后精确落地。
final class DuoLayoutAwarePDFView: PDFView {
    var onLayoutReady: ((CGSize) -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayoutReady?(bounds.size)
    }
}

/// iOS 端基于 `PDFKit.PDFView` 的原生 PDF 渲染视图：支持 1-based 精准跳页、捏合缩放保持与选中文本回传。
struct PDFKitCanvasView: UIViewRepresentable {
    let url: URL
    var document: PDFDocument? = nil
    let targetPage: Int
    let zoomScale: CGFloat
    let autoScales: Bool
    var onDocumentLoaded: ((Int) -> Void)?
    var onPageChanged: ((Int) -> Void)?
    /// 选区变化：选中文本 + 选区真实所在页（1-based，来自 `currentSelection.pages.first`）。
    var onSelectionChanged: ((String, Int?) -> Void)?
    var onScaleChanged: ((CGFloat) -> Void)? = nil
    /// 递增即清空 PDFView 当前选区（引用插入后防连点重复）。
    var selectionClearToken: Int = 0
    /// 全文检索高亮选区列表（全部命中）。
    var highlightedSelections: [PDFSelection] = []
    /// 当前跳转定位的检索命中选区。
    var activeSearchSelection: PDFSelection? = nil
    /// 递增即同步刷新高亮并滚动至 `activeSearchSelection`。
    var searchHighlightToken: Int = 0

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onDocumentLoaded: onDocumentLoaded,
            onPageChanged: onPageChanged,
            onSelectionChanged: onSelectionChanged,
            onScaleChanged: onScaleChanged
        )
    }

    func makeUIView(context: Context) -> PDFView {
        let pdfView = DuoLayoutAwarePDFView()
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.displaysPageBreaks = true
        pdfView.autoScales = autoScales
        pdfView.backgroundColor = .secondarySystemBackground
        context.coordinator.attach(to: pdfView)
        pdfView.onLayoutReady = { [weak coordinator = context.coordinator] size in
            coordinator?.handleLayoutReady(size: size)
        }
        applyState(to: pdfView, coordinator: context.coordinator)
        return pdfView
    }

    func updateUIView(_ pdfView: PDFView, context: Context) {
        context.coordinator.onDocumentLoaded = onDocumentLoaded
        context.coordinator.onPageChanged = onPageChanged
        context.coordinator.onSelectionChanged = onSelectionChanged
        context.coordinator.onScaleChanged = onScaleChanged
        if context.coordinator.appliedSelectionClearToken != selectionClearToken {
            context.coordinator.appliedSelectionClearToken = selectionClearToken
            pdfView.clearSelection()
        }
        applyState(to: pdfView, coordinator: context.coordinator)
        context.coordinator.applySearchHighlight(
            selections: highlightedSelections,
            active: activeSearchSelection,
            token: searchHighlightToken,
            to: pdfView
        )
    }

    private func applyState(to pdfView: PDFView, coordinator: Coordinator) {
        coordinator.desiredAutoScales = autoScales
        coordinator.desiredZoomScale = zoomScale

        if coordinator.loadedURL != url || pdfView.document !== document {
            coordinator.loadedURL = url
            coordinator.lastAppliedPage = nil
            coordinator.pendingTargetPage = nil
            coordinator.hasAppliedInitialScale = false
            coordinator.withProgrammaticState {
                pdfView.document = document
                pdfView.highlightedSelections = nil
            }
            if let document {
                let total = max(1, document.pageCount)
                Task { @MainActor in
                    coordinator.onDocumentLoaded?(total)
                }
            }
        }

        coordinator.applyScale(to: pdfView, autoScales: autoScales, zoomScale: zoomScale)
        coordinator.applyTargetPage(targetPage, to: pdfView)
    }

    @MainActor
    final class Coordinator: NSObject {
        var loadedURL: URL?
        var lastAppliedPage: Int?
        var pendingTargetPage: Int?
        var desiredAutoScales: Bool = true
        var desiredZoomScale: CGFloat = 1.0
        var hasAppliedInitialScale: Bool = false
        var isApplyingProgrammaticState = false
        weak var pdfView: PDFView?
        var onDocumentLoaded: ((Int) -> Void)?
        var onPageChanged: ((Int) -> Void)?
        var onSelectionChanged: ((String, Int?) -> Void)?
        var onScaleChanged: ((CGFloat) -> Void)?
        var appliedSelectionClearToken: Int = 0
        var appliedSearchHighlightToken: Int = 0

        init(
            onDocumentLoaded: ((Int) -> Void)?,
            onPageChanged: ((Int) -> Void)?,
            onSelectionChanged: ((String, Int?) -> Void)?,
            onScaleChanged: ((CGFloat) -> Void)? = nil
        ) {
            self.onDocumentLoaded = onDocumentLoaded
            self.onPageChanged = onPageChanged
            self.onSelectionChanged = onSelectionChanged
            self.onScaleChanged = onScaleChanged
        }

        func attach(to view: PDFView) {
            pdfView = view
            let nc = NotificationCenter.default
            nc.addObserver(self, selector: #selector(handlePageChanged(_:)), name: .PDFViewPageChanged, object: view)
            nc.addObserver(self, selector: #selector(handleSelectionChanged(_:)), name: .PDFViewSelectionChanged, object: view)
            nc.addObserver(self, selector: #selector(handleScaleChanged(_:)), name: .PDFViewScaleChanged, object: view)
        }

        func withProgrammaticState(_ block: () -> Void) {
            let previous = isApplyingProgrammaticState
            isApplyingProgrammaticState = true
            defer { isApplyingProgrammaticState = previous }
            block()
        }

        func applyScale(to pdfView: PDFView, autoScales: Bool, zoomScale: CGFloat) {
            guard DuoPDFWorkbenchPolicy.canCommitInitialPageNavigation(boundsWidth: pdfView.bounds.width) else {
                return
            }
            hasAppliedInitialScale = true
            withProgrammaticState {
                if autoScales {
                    if !pdfView.autoScales {
                        pdfView.autoScales = true
                    }
                    let fit = pdfView.scaleFactorForSizeToFit
                    if fit.isFinite && fit > 0 && abs(pdfView.scaleFactor - fit) > DuoPDFWorkbenchPolicy.scaleSyncEpsilon {
                        pdfView.scaleFactor = fit
                    }
                } else {
                    if pdfView.autoScales {
                        pdfView.autoScales = false
                    }
                    let minScale = max(DuoPDFWorkbenchPolicy.minZoomScale, pdfView.minScaleFactor)
                    let maxScale = max(minScale, min(DuoPDFWorkbenchPolicy.maxZoomScale, pdfView.maxScaleFactor))
                    let targetScale = min(max(zoomScale, minScale), maxScale)
                    if targetScale.isFinite && abs(pdfView.scaleFactor - targetScale) > DuoPDFWorkbenchPolicy.scaleSyncEpsilon {
                        pdfView.scaleFactor = targetScale
                    }
                }
            }
        }

        func applySearchHighlight(
            selections: [PDFSelection],
            active: PDFSelection?,
            token: Int,
            to pdfView: PDFView
        ) {
            guard appliedSearchHighlightToken != token else { return }
            appliedSearchHighlightToken = token
            withProgrammaticState {
                pdfView.highlightedSelections = selections.isEmpty ? nil : selections
                if let active {
                    pdfView.go(to: active)
                    pdfView.setCurrentSelection(active, animate: true)
                    if let doc = pdfView.document, let page = active.pages.first {
                        let idx = doc.index(for: page)
                        if idx >= 0 && idx < doc.pageCount {
                            lastAppliedPage = idx + 1
                            pendingTargetPage = nil
                        }
                    }
                }
            }
        }

        func applyTargetPage(_ targetPage: Int, to pdfView: PDFView) {
            guard let doc = pdfView.document, doc.pageCount > 0 else { return }
            let clamped = DuoFoldEscalationPlanner.clampedPDFPage(targetPage, pageCount: doc.pageCount)

            // 视口尚未获得有效宽度时暂缓执行 `go(to:)` 与锁定 `lastAppliedPage`，防止折展恢复漂回第 1 页。
            guard DuoPDFWorkbenchPolicy.canCommitInitialPageNavigation(boundsWidth: pdfView.bounds.width) else {
                pendingTargetPage = clamped
                return
            }

            let currentIdx = pdfView.currentPage.map { doc.index(for: $0) + 1 }
            if lastAppliedPage != clamped && currentIdx != clamped,
               let page = doc.page(at: clamped - 1) {
                withProgrammaticState {
                    pdfView.go(to: page)
                    lastAppliedPage = clamped
                    pendingTargetPage = nil
                }
            } else if lastAppliedPage == nil {
                lastAppliedPage = clamped
                pendingTargetPage = nil
            }
        }

        func handleLayoutReady(size: CGSize) {
            guard DuoPDFWorkbenchPolicy.canCommitInitialPageNavigation(boundsWidth: size.width),
                  let view = pdfView else { return }
            if let pending = pendingTargetPage {
                applyScale(to: view, autoScales: desiredAutoScales, zoomScale: desiredZoomScale)
                applyTargetPage(pending, to: view)
            } else if !hasAppliedInitialScale {
                applyScale(to: view, autoScales: desiredAutoScales, zoomScale: desiredZoomScale)
            }
        }

        @objc private func handlePageChanged(_ note: Notification) {
            guard !isApplyingProgrammaticState,
                  pendingTargetPage == nil,
                  let view = pdfView,
                  DuoPDFWorkbenchPolicy.canCommitInitialPageNavigation(boundsWidth: view.bounds.width),
                  let doc = view.document,
                  let page = view.currentPage else { return }
            let oneBased = doc.index(for: page) + 1
            guard oneBased >= 1 else { return }
            lastAppliedPage = oneBased
            Task { @MainActor [weak self] in
                self?.onPageChanged?(oneBased)
            }
        }

        @objc private func handleSelectionChanged(_ note: Notification) {
            guard let view = pdfView else { return }
            let selection = view.currentSelection
            let selected = selection?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            // 选区页码取选区真实所在页，而非当前视口滚到的页。
            let selectionPage: Int? = {
                guard let doc = view.document, let first = selection?.pages.first else { return nil }
                let index = doc.index(for: first)
                return index >= 0 && index < doc.pageCount ? index + 1 : nil
            }()
            Task { @MainActor [weak self] in
                self?.onSelectionChanged?(selected, selectionPage)
            }
        }

        @objc private func handleScaleChanged(_ note: Notification) {
            guard !isApplyingProgrammaticState,
                  let view = pdfView,
                  DuoPDFWorkbenchPolicy.canCommitInitialPageNavigation(boundsWidth: view.bounds.width) else { return }
            let reported = view.scaleFactor
            guard DuoPDFWorkbenchPolicy.shouldTreatScaleNotificationAsUserGesture(
                reportedScale: reported,
                scaleFactorForSizeToFit: view.scaleFactorForSizeToFit,
                isCurrentlyAutoScaling: desiredAutoScales
            ) else { return }

            let clamped = DuoPDFWorkbenchPolicy.clampedZoomScale(reported)
            guard desiredAutoScales || abs(clamped - desiredZoomScale) > 0.005 else { return }
            desiredAutoScales = false
            desiredZoomScale = clamped
            Task { @MainActor [weak self] in
                self?.onScaleChanged?(clamped)
            }
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }
    }
}
#endif

// MARK: - 原生 PDF 对照工作台视图

/// iPhone Duo 折痕双栏 Studio 的原生 PDF 对照阅读器：
/// 支持后台异步加载与内存缓存、捏合缩放保持、1-based 页码精准跳转、7.6" 竖屏半宽响应式工具栏与引用追问。
struct PDFWorkbenchView: View {
    @Bindable var viewModel: AppViewModel
    @Bindable var coordinator: DuoWorkbenchCoordinator
    var isClamshellTopPane: Bool = false
    var onQuoteInserted: (() -> Void)? = nil

    @Environment(\.duoLayoutContext) private var duoContext
    @State private var showFileImporter = false
    @State private var importError: String?
    @State private var showJumpField = false
    @State private var pageJumpInput = ""
    @State private var detectedPageCount: Int?
    @State private var cachedDocuments: [URL: PDFDocument] = [:]
    @State private var cachedDocumentOrder: [URL] = []
    @State private var isLoadingDocument = false
    @State private var loadError: String?
    @State private var toolbarWidth: CGFloat = 0
    @State private var containerHeight: CGFloat = 0
    @State private var selectionPage: Int?
    @State private var selectionClearToken = 0
    @State private var quoteInsertionGuard = DuoPDFQuoteInsertionGuard()
    @State private var showSearchBar = false
    @State private var searchQuery = ""
    @State private var searchMatches: [DuoPDFSearchMatch] = []
    @State private var activeSearchMatchIndex: Int?
    @State private var searchHighlightToken = 0
    @State private var isSearching = false
    @State private var searchTask: Task<Void, Never>?
    @State private var showOutlinePopover = false
    @State private var outlineItems: [DuoPDFOutlineItem] = []
    @FocusState private var isJumpFieldFocused: Bool
    @FocusState private var isSearchFieldFocused: Bool

    init(
        viewModel: AppViewModel,
        coordinator: DuoWorkbenchCoordinator,
        isClamshellTopPane: Bool = false,
        onQuoteInserted: (() -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.coordinator = coordinator
        self.isClamshellTopPane = isClamshellTopPane
        self.onQuoteInserted = onQuoteInserted
    }

    private var effectiveClamshellCompact: Bool {
        DuoPDFWorkbenchPolicy.usesClamshellCompactLayout(
            isExplicitClamshellTopPane: isClamshellTopPane,
            isInnerUnfolded: duoContext.isInnerUnfolded,
            hingeAxis: duoContext.hingeAxis,
            containerHeight: containerHeight
        )
    }

    private var hasTextSelection: Bool {
        !coordinator.pdfSelectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static let maxCachedDocuments = 6
    private static let zoomPresets: [CGFloat] = [0.75, 1.0, 1.25, 1.5, 2.0]

    private var tint: Color { viewModel.currentMode.kownTint }

    private var effectiveTotalPages: Int {
        max(1, detectedPageCount ?? coordinator.activePDF?.totalPages ?? 1)
    }

    /// 合并当前会话附件中的 PDF 与最近打开的 PDF（按路径去重）。
    private var availablePDFs: [DuoPDFDocumentTarget] {
        var result: [DuoPDFDocumentTarget] = []
        var seen = Set<String>()
        for target in coordinator.recentPDFs + viewModel.attachedPDFTargets() {
            if seen.insert(target.url.path).inserted {
                result.append(target)
            }
        }
        return result
    }

    var body: some View {
        let isClamshell = effectiveClamshellCompact
        let stage1 = VStack(spacing: 0) {
            if !isClamshell || coordinator.activePDF == nil {
                documentBar
                Divider()
            }
            if let activePDF = coordinator.activePDF {
                if showSearchBar {
                    searchBar(for: activePDF)
                    Divider()
                }
                ZStack {
                    if let cachedDoc = cachedDocuments[activePDF.url] {
                        PDFKitCanvasView(
                            url: activePDF.url,
                            document: cachedDoc,
                            targetPage: coordinator.currentPDFPage,
                            zoomScale: coordinator.pdfZoomScale,
                            autoScales: coordinator.pdfAutoScales,
                            onDocumentLoaded: { total in
                                syncLoadedPageCount(total, for: activePDF)
                            },
                            onPageChanged: { newPage in
                                coordinator.setPDFPage(newPage, totalPages: effectiveTotalPages)
                            },
                            onSelectionChanged: { selected, page in
                                coordinator.pdfSelectedText = selected
                                selectionPage = selected.isEmpty ? nil : page
                            },
                            onScaleChanged: { newScale in
                                coordinator.syncPDFZoomFromUserGesture(scale: newScale)
                            },
                            selectionClearToken: selectionClearToken,
                            highlightedSelections: searchMatches.map(\.selection),
                            activeSearchSelection: activeSearchMatch?.selection,
                            searchHighlightToken: searchHighlightToken
                        )
                    } else if let loadError {
                        VStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.title2)
                                .foregroundStyle(.orange)
                            Text(loadError)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 20)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        VStack(spacing: 10) {
                            ProgressView()
                            Text("正在后台加载 PDF…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                pageAndZoomToolbar(for: activePDF, isClamshell: isClamshell)
                if !isClamshell || hasTextSelection {
                    Divider()
                    quoteActionBar(for: activePDF)
                }
            } else {
                emptyPDFState
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { newHeight in
            if abs(containerHeight - newHeight) >= 1 {
                containerHeight = newHeight
            }
        }
        .onAppear {
            if coordinator.activePDF == nil, let first = viewModel.latestAttachedPDFTarget() {
                coordinator.selectPDF(first)
            }
        }
        .onChange(of: isJumpFieldFocused) { _, focused in
            coordinator.setWorkbenchInputFocused(focused, source: "pdfJump")
        }
        .onChange(of: isSearchFieldFocused) { _, focused in
            coordinator.setWorkbenchInputFocused(focused, source: "pdfSearch")
        }
        .onDisappear {
            searchTask?.cancel()
            coordinator.setWorkbenchInputFocused(false, source: "pdfJump")
            coordinator.setWorkbenchInputFocused(false, source: "pdfSearch")
        }
        .kownEraseToAnyView()

        let stage2 = stage1
            .task(id: coordinator.activePDF?.url) {
                await loadActivePDFIfNeeded()
            }
            .onChange(of: searchQuery) { _, newValue in
                schedulePDFSearch(query: newValue)
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.pdf],
                allowsMultipleSelection: false
            ) { result in
                handleImportedPDF(result)
            }
            .kownEraseToAnyView()

        stage2
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("kown.pdfWorkbench")
    }

    // MARK: - 顶部文档选择与导入栏

    private var documentBar: some View {
        let touchTargetHeight = iPhoneDuoChromeMetrics.headerButtonSide
        return HStack(spacing: 8) {
            if let active = coordinator.activePDF {
                if availablePDFs.count > 1 {
                    Menu {
                        ForEach(availablePDFs) { doc in
                            Button {
                                detectedPageCount = cachedDocuments[doc.url].map { max(1, $0.pageCount) }
                                coordinator.selectPDF(doc)
                            } label: {
                                if doc.url == active.url {
                                    Label(doc.title, systemImage: "checkmark")
                                } else {
                                    Label(doc.title, systemImage: "doc.richtext")
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "doc.richtext.fill")
                                .foregroundStyle(tint)
                            Text(active.title)
                                .font(.caption.weight(.bold))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Image(systemName: "chevron.down")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .frame(minHeight: touchTargetHeight)
                        .background(Color.platformControlBackground.opacity(0.65), in: Capsule())
                        .contentShape(Capsule())
                    }
                    #if os(macOS)
                    .menuStyle(.borderlessButton)
                    #else
                    .buttonStyle(.plain)
                    #endif
                    .accessibilityIdentifier("kown.pdfDocumentSwitcher")
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.richtext.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(tint)
                        Text(active.title)
                            .font(.caption.weight(.bold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .frame(minHeight: touchTargetHeight)
                }
            } else {
                Label("选择 PDF 对照阅读", systemImage: "doc.richtext")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 6)

            if coordinator.activePDF != nil {
                if !outlineItems.isEmpty {
                    outlineMenuButton(side: iPhoneDuoChromeMetrics.findControlButtonSide)
                }

                Button {
                    toggleSearchBar()
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(showSearchBar ? .white : tint)
                        .frame(
                            width: iPhoneDuoChromeMetrics.findControlButtonSide,
                            height: iPhoneDuoChromeMetrics.findControlButtonSide
                        )
                        .background(
                            showSearchBar ? tint : tint.opacity(0.11),
                            in: Circle()
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showSearchBar ? "关闭文档内搜索" : "搜索 PDF 内容")
                .accessibilityIdentifier("kown.pdfSearchToggle")
            }

            Button {
                showFileImporter = true
            } label: {
                Label("打开 PDF", systemImage: "folder.badge.plus")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 10)
                    .frame(minHeight: iPhoneDuoChromeMetrics.findControlButtonSide)
                    .background(tint.opacity(0.11), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityIdentifier("kown.pdfOpenButton")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var activeSearchMatch: DuoPDFSearchMatch? {
        guard let idx = activeSearchMatchIndex, searchMatches.indices.contains(idx) else { return nil }
        return searchMatches[idx]
    }

    private func outlineMenuButton(side: CGFloat) -> some View {
        Button {
            showOutlinePopover.toggle()
        } label: {
            Image(systemName: "list.bullet.indent")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(showOutlinePopover ? .white : tint)
                .frame(width: side, height: side)
                .background(showOutlinePopover ? tint : tint.opacity(0.11), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("文档目录大纲")
        .accessibilityIdentifier("kown.pdfOutlineButton")
        .popover(isPresented: $showOutlinePopover) {
            outlinePopoverContent
        }
    }

    private var outlinePopoverContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("文档目录（\(outlineItems.count)）", systemImage: "list.bullet.indent")
                    .font(.caption.weight(.bold))
                Spacer()
                Button("关闭") { showOutlinePopover = false }
                    .font(.caption2.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(outlineItems) { item in
                        let isCurrent = coordinator.currentPDFPage == item.pageNumber
                        Button {
                            coordinator.setPDFPage(item.pageNumber, totalPages: effectiveTotalPages)
                            showOutlinePopover = false
                        } label: {
                            HStack(spacing: 6) {
                                Text(item.title)
                                    .font(item.depth == 0 ? .caption.weight(.semibold) : .caption2)
                                    .foregroundStyle(isCurrent ? tint : .primary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 8)
                                Text("P.\(item.pageNumber)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(isCurrent ? tint : .secondary)
                            }
                            .padding(.leading, CGFloat(min(item.depth, 3)) * 12 + 10)
                            .padding(.trailing, 10)
                            .padding(.vertical, 7)
                            .background(
                                isCurrent ? tint.opacity(0.10) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(6)
            }
        }
        .frame(minWidth: 260, idealWidth: 300, maxHeight: 360)
    }

    private func searchBar(for activePDF: DuoPDFDocumentTarget) -> some View {
        let side = iPhoneDuoChromeMetrics.findControlButtonSide
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("在当前 PDF 中搜索关键词…", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.caption)
                        .focused($isSearchFieldFocused)
                        .onSubmit {
                            stepSearchMatch(by: 1)
                        }
                    if isSearching {
                        ProgressView().controlSize(.mini)
                    } else if !trimmed.isEmpty {
                        Text(searchMatches.isEmpty
                             ? "0 命中"
                             : "\((activeSearchMatchIndex ?? 0) + 1)/\(searchMatches.count)")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(searchMatches.isEmpty ? .orange : .secondary)
                    }
                    if !searchQuery.isEmpty {
                        Button {
                            clearSearchState(closeBar: false)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清空搜索关键词")
                    }
                }
                .padding(.horizontal, 10)
                .frame(minHeight: side)
                .background(Color.platformTextBackground.opacity(0.85), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                }

                Button {
                    stepSearchMatch(by: -1)
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.caption.weight(.bold))
                        .frame(width: side, height: side)
                        .background(Color.platformControlBackground.opacity(0.65), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(searchMatches.isEmpty)
                .accessibilityLabel("上一个搜索命中")
                .accessibilityIdentifier("kown.pdfSearchPrev")

                Button {
                    stepSearchMatch(by: 1)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .frame(width: side, height: side)
                        .background(Color.platformControlBackground.opacity(0.65), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(searchMatches.isEmpty)
                .accessibilityLabel("下一个搜索命中")
                .accessibilityIdentifier("kown.pdfSearchNext")

                Button {
                    clearSearchState(closeBar: true)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: side, height: side)
                        .background(Color.platformControlBackground.opacity(0.65), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭搜索栏")
            }

            if let match = activeSearchMatch, !match.snippet.isEmpty {
                HStack(spacing: 6) {
                    Text("P.\(match.pageNumber)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(tint)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(tint.opacity(0.12), in: Capsule())
                    Text(match.snippet)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                }
                .accessibilityIdentifier("kown.pdfSearchSnippet")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial)
    }

    // MARK: - 翻页、精准跳页与缩放栏（7.6" 竖屏 323pt 响应式零溢出）

    private func pageAndZoomToolbar(for pdf: DuoPDFDocumentTarget, isClamshell: Bool = false) -> some View {
        let side = iPhoneDuoChromeMetrics.findControlButtonSide
        let total = effectiveTotalPages
        let current = DuoFoldEscalationPlanner.clampedPDFPage(coordinator.currentPDFPage, pageCount: total)
        let zoomPercent = Int((coordinator.pdfZoomScale * 100).rounded())
        let preferCompactZoom = isClamshell || DuoPDFWorkbenchPolicy.usesCompactZoomMenu(availableWidth: toolbarWidth)

        return VStack(spacing: 6) {
            HStack(spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    if !preferCompactZoom {
                        fullPageAndZoomRow(side: side, current: current, total: total, zoomPercent: zoomPercent)
                    }
                    compactPageAndZoomRow(side: side, current: current, total: total, zoomPercent: zoomPercent)
                }

                if isClamshell {
                    if !outlineItems.isEmpty {
                        outlineMenuButton(side: side)
                    }

                    Button {
                        toggleSearchBar()
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(showSearchBar ? .white : tint)
                            .frame(width: side, height: side)
                            .background(showSearchBar ? tint : tint.opacity(0.11), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("搜索 PDF 内容")

                    Button {
                        showFileImporter = true
                    } label: {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(tint)
                            .frame(width: side, height: side)
                            .background(tint.opacity(0.11), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("打开 PDF")
                    .accessibilityIdentifier("kown.pdfClamshellOpenButton")

                    if !hasTextSelection {
                        Button {
                            insertQuote(from: pdf, page: current)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "text.quote")
                                    .font(.caption2.weight(.bold))
                                Text("引第\(current)页")
                                    .font(.caption2.weight(.bold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .frame(minHeight: side)
                            .background(tint, in: Capsule())
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .fixedSize(horizontal: true, vertical: false)
                        .accessibilityLabel("将第 \(current) 页引用到输入框追问")
                        .accessibilityIdentifier("kown.pdfClamshellQuoteButton")
                    }
                }
            }

            if showJumpField {
                HStack(spacing: 8) {
                    Text("跳至页码 (1-\(total))")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    TextField("页码", text: $pageJumpInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospacedDigit())
                        .frame(width: 72)
                        .frame(minHeight: side)
                        .focused($isJumpFieldFocused)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        .toolbar {
                            ToolbarItemGroup(placement: .keyboard) {
                                if isJumpFieldFocused {
                                    Button("完成") {
                                        isJumpFieldFocused = false
                                    }
                                    Spacer()
                                    Button("跳转") {
                                        commitPageJump()
                                    }
                                    .fontWeight(.bold)
                                }
                            }
                        }
                        #endif
                        .onSubmit { commitPageJump() }
                    Button {
                        commitPageJump()
                    } label: {
                        Text("跳转")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .frame(minHeight: side)
                            .background(tint, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("kown.pdfJumpSubmit")
                    Spacer(minLength: 0)
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, isClamshell ? 4 : 7)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            toolbarWidth = newWidth
        }
        .background(.ultraThinMaterial)
    }

    private func fullPageAndZoomRow(side: CGFloat, current: Int, total: Int, zoomPercent: Int) -> some View {
        HStack(spacing: 6) {
            pageNavigationControls(side: side, current: current, total: total, isCompact: false)

            Spacer(minLength: 4)

            // 宽列展示独立 - / 适配 / + 缩放按钮组
            HStack(spacing: 4) {
                Button {
                    coordinator.adjustPDFZoom(by: -DuoPDFWorkbenchPolicy.zoomStep)
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                        .font(.system(size: 12, weight: .bold))
                        .frame(width: side, height: side)
                        .background(Color.platformControlBackground.opacity(0.65), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("缩小")

                Button {
                    coordinator.resetPDFAutoScale()
                } label: {
                    Text(coordinator.pdfAutoScales ? "适配" : "\(zoomPercent)%")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(coordinator.pdfAutoScales ? tint : .secondary)
                        .padding(.horizontal, 8)
                        .frame(minHeight: side)
                        .background(
                            coordinator.pdfAutoScales ? tint.opacity(0.12) : Color.platformControlBackground.opacity(0.65),
                            in: Capsule()
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("重置缩放适配页面")

                Button {
                    coordinator.adjustPDFZoom(by: DuoPDFWorkbenchPolicy.zoomStep)
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                        .font(.system(size: 12, weight: .bold))
                        .frame(width: side, height: side)
                        .background(Color.platformControlBackground.opacity(0.65), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("放大")
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func compactPageAndZoomRow(side: CGFloat, current: Int, total: Int, zoomPercent: Int) -> some View {
        HStack(spacing: 6) {
            pageNavigationControls(side: side, current: current, total: total, isCompact: true)

            Spacer(minLength: 4)

            // 窄半屏（< 360pt，如 7.6" 竖屏 323pt）收敛为单颗 44pt 缩放百分比 Menu
            Menu {
                Button {
                    coordinator.adjustPDFZoom(by: DuoPDFWorkbenchPolicy.zoomStep)
                } label: {
                    Label("放大 (+20%)", systemImage: "plus.magnifyingglass")
                }

                Button {
                    coordinator.adjustPDFZoom(by: -DuoPDFWorkbenchPolicy.zoomStep)
                } label: {
                    Label("缩小 (-20%)", systemImage: "minus.magnifyingglass")
                }

                Divider()

                Button {
                    coordinator.resetPDFAutoScale()
                } label: {
                    if coordinator.pdfAutoScales {
                        Label("适配页面宽度", systemImage: "checkmark")
                    } else {
                        Label("适配页面宽度", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                }

                ForEach(Self.zoomPresets, id: \.self) { preset in
                    let pct = Int((preset * 100).rounded())
                    let isSelected = !coordinator.pdfAutoScales && abs(coordinator.pdfZoomScale - preset) < 0.03
                    Button {
                        coordinator.setPDFZoomScale(preset)
                    } label: {
                        if isSelected {
                            Label("\(pct)%", systemImage: "checkmark")
                        } else {
                            Text("\(pct)%")
                        }
                    }
                }
            } label: {
                HStack(spacing: 3) {
                    Text(coordinator.pdfAutoScales ? "适配" : "\(zoomPercent)%")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(coordinator.pdfAutoScales ? tint : .primary)
                .padding(.horizontal, 10)
                .frame(minWidth: side, minHeight: side)
                .background(
                    coordinator.pdfAutoScales ? tint.opacity(0.12) : Color.platformControlBackground.opacity(0.65),
                    in: Capsule()
                )
                .contentShape(Capsule())
            }
            #if os(macOS)
            .menuStyle(.borderlessButton)
            #else
            .buttonStyle(.plain)
            #endif
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel("缩放选项，当前\(coordinator.pdfAutoScales ? "适配页面" : "\(zoomPercent)%")")
            .accessibilityIdentifier("kown.pdfCompactZoomMenu")
        }
    }

    @ViewBuilder
    private func pageNavigationControls(side: CGFloat, current: Int, total: Int, isCompact: Bool) -> some View {
        Button {
            coordinator.stepPDFPage(by: -1)
        } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: 13, weight: .bold))
                .frame(width: side, height: side)
                .background(Color.platformControlBackground.opacity(0.65), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(current <= 1)
        .accessibilityLabel("上一页")
        .accessibilityIdentifier("kown.pdfPrevPage")

        Button {
            pageJumpInput = "\(current)"
            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                showJumpField.toggle()
            }
            isJumpFieldFocused = showJumpField
        } label: {
            Text(isCompact ? "\(current) / \(total)" : "第 \(current) / \(total) 页")
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, isCompact ? 8 : 10)
                .frame(minHeight: side)
                .background(Color.platformControlBackground.opacity(0.65), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: !isCompact, vertical: false)
        .accessibilityLabel("跳转页码，当前第 \(current) 页，共 \(total) 页")
        .accessibilityIdentifier("kown.pdfPageIndicator")

        Button {
            coordinator.stepPDFPage(by: 1)
        } label: {
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .bold))
                .frame(width: side, height: side)
                .background(Color.platformControlBackground.opacity(0.65), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(current >= total)
        .accessibilityLabel("下一页")
        .accessibilityIdentifier("kown.pdfNextPage")
    }

    // MARK: - 引用当前页 / 选中文本追问栏

    private func quoteActionBar(for pdf: DuoPDFDocumentTarget) -> some View {
        let hasSelection = !coordinator.pdfSelectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let current = DuoPDFQuotePolicy.resolvedQuotePage(
            selectionPage: hasSelection ? selectionPage : nil,
            viewportPage: coordinator.currentPDFPage,
            pageCount: effectiveTotalPages
        )
        return VStack(alignment: .leading, spacing: 6) {
            if hasSelection {
                Text("已选中：\(coordinator.pdfSelectedText)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button {
                insertQuote(from: pdf, page: current)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: hasSelection ? "text.quote" : "doc.text.magnifyingglass")
                        .font(.caption.weight(.bold))
                    Text(hasSelection ? "将选中文本引用到输入框追问" : "将第 \(current) 页引用到输入框追问")
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 4)
                    Image(systemName: "arrow.up.left.circle.fill")
                        .font(.callout)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: max(36, iPhoneDuoChromeMetrics.findControlButtonSide))
                .background(
                    LinearGradient(
                        colors: [tint, viewModel.currentMode.kownSecondaryTint.opacity(0.86)],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("kown.pdfQuoteToComposer")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: - 空态（列出当前会话 PDF 附件或打开本地 PDF）

    private var emptyPDFState: some View {
        VStack(spacing: 14) {
            Image(systemName: "doc.richtext")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(tint.opacity(0.75))
            Text("PDF 原生对照阅读工作台")
                .font(.headline.weight(.bold))
            Text("在左栏对话追问的同时，右栏对照查看 PDF 原文、精准跳页，并一键引用选中段落或当前页提问。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            if let importError {
                Text(importError)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 18)
            }

            if !availablePDFs.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("当前会话 PDF")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                    ForEach(availablePDFs) { doc in
                        Button {
                            detectedPageCount = cachedDocuments[doc.url].map { max(1, $0.pageCount) }
                            coordinator.selectPDF(doc)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "doc.richtext.fill")
                                    .foregroundStyle(tint)
                                Text(doc.title)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                Spacer()
                                Text("\(doc.totalPages) 页")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 12)
                            .frame(minHeight: max(38, iPhoneDuoChromeMetrics.findControlButtonSide))
                            .background(Color.platformControlBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
            }

            Button {
                showFileImporter = true
            } label: {
                Label("打开本地 PDF 文件", systemImage: "folder.badge.plus")
                    .font(.callout.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(minHeight: iPhoneDuoChromeMetrics.headerButtonSide)
                    .background(tint, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 20)
        .background(Color.platformControlBackground.opacity(0.35))
    }

    // MARK: - 后台异步加载与缓存管理

    private func loadActivePDFIfNeeded() async {
        clearSearchState(closeBar: false)
        guard let activePDF = coordinator.activePDF else {
            loadError = nil
            isLoadingDocument = false
            outlineItems = []
            return
        }
        let targetURL = activePDF.url
        loadError = nil

        if let existing = cachedDocuments[targetURL] {
            outlineItems = DuoPDFOutlineExtractor.extract(from: existing)
            syncLoadedPageCount(max(1, existing.pageCount), for: activePDF)
            isLoadingDocument = false
            return
        }

        outlineItems = []
        isLoadingDocument = true
        let loaded = await DuoPDFDocumentLoader.load(url: targetURL)
        guard !Task.isCancelled, coordinator.activePDF?.url == targetURL else { return }
        isLoadingDocument = false

        if loaded.isLocked {
            loadError = "该 PDF 受口令加密保护，无法直接阅读"
            return
        }
        guard let doc = loaded.document else {
            loadError = "无法加载该 PDF 文件，请确认文件存在且未损坏"
            return
        }
        cacheDocument(doc, for: targetURL)
        outlineItems = DuoPDFOutlineExtractor.extract(from: doc)
        syncLoadedPageCount(loaded.pageCount, for: activePDF)
    }

    private func cacheDocument(_ doc: PDFDocument, for url: URL) {
        cachedDocuments[url] = doc
        cachedDocumentOrder.removeAll { $0 == url }
        cachedDocumentOrder.insert(url, at: 0)
        let pageCounts = cachedDocuments.mapValues { max(1, $0.pageCount) }
        let victims = DuoPDFCachePolicy.urlsToEvict(
            order: cachedDocumentOrder,
            pageCounts: pageCounts,
            activeURL: url
        )
        for evicted in victims {
            cachedDocuments.removeValue(forKey: evicted)
            cachedDocumentOrder.removeAll { $0 == evicted }
        }
    }

    // MARK: - 文档内关键词搜索与命中高亮跳转

    private func toggleSearchBar() {
        withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
            showSearchBar.toggle()
        }
        if showSearchBar {
            isSearchFieldFocused = true
            if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                schedulePDFSearch(query: searchQuery)
            }
        } else {
            clearSearchState(closeBar: true)
        }
    }

    private func clearSearchState(closeBar: Bool) {
        searchTask?.cancel()
        searchTask = nil
        isSearching = false
        if closeBar {
            showSearchBar = false
            isSearchFieldFocused = false
        }
        searchQuery = ""
        if !searchMatches.isEmpty || activeSearchMatchIndex != nil {
            searchMatches = []
            activeSearchMatchIndex = nil
            searchHighlightToken &+= 1
        }
    }

    private func schedulePDFSearch(query: String) {
        searchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let activeURL = coordinator.activePDF?.url,
              let doc = cachedDocuments[activeURL] else {
            isSearching = false
            if !searchMatches.isEmpty || activeSearchMatchIndex != nil {
                searchMatches = []
                activeSearchMatchIndex = nil
                searchHighlightToken &+= 1
            }
            return
        }
        isSearching = true
        searchTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            let matches = DuoPDFSearchEngine.search(query: trimmed, in: doc)
            guard !Task.isCancelled, coordinator.activePDF?.url == activeURL else { return }
            isSearching = false
            searchMatches = matches
            if let first = matches.first {
                activeSearchMatchIndex = 0
                coordinator.setPDFPage(first.pageNumber, totalPages: effectiveTotalPages)
            } else {
                activeSearchMatchIndex = nil
            }
            searchHighlightToken &+= 1
        }
    }

    private func stepSearchMatch(by delta: Int) {
        guard let next = DuoPDFSearchEngine.nextIndex(
            current: activeSearchMatchIndex,
            total: searchMatches.count,
            step: delta
        ) else { return }
        activeSearchMatchIndex = next
        let match = searchMatches[next]
        coordinator.setPDFPage(match.pageNumber, totalPages: effectiveTotalPages)
        searchHighlightToken &+= 1
    }

    private func syncLoadedPageCount(_ total: Int, for activePDF: DuoPDFDocumentTarget) {
        let safeTotal = max(1, total)
        detectedPageCount = safeTotal
        if coordinator.activePDF?.url == activePDF.url, activePDF.totalPages != safeTotal {
            let updated = DuoPDFDocumentTarget(
                id: activePDF.id,
                title: activePDF.title,
                url: activePDF.url,
                totalPages: safeTotal
            )
            coordinator.activePDF = updated
        }
        coordinator.setPDFPage(coordinator.currentPDFPage, totalPages: safeTotal)
    }

    // MARK: - 动作辅助

    private func commitPageJump() {
        let trimmed = pageJumpInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parsed = Int(trimmed) {
            coordinator.setPDFPage(parsed, totalPages: effectiveTotalPages)
        }
        isJumpFieldFocused = false
        withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
            showJumpField = false
        }
    }

    private func insertQuote(from pdf: DuoPDFDocumentTarget, page: Int) {
        // 防连点：短时间内的重复点击直接忽略。
        guard quoteInsertionGuard.shouldInsert() else { return }
        let selected = coordinator.pdfSelectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        var pageExcerpt: String? = nil
        // 直接从内存已缓存的 PDFDocument 提取文本，严禁在主线程重新读盘构造 PDFDocument。
        if selected.isEmpty, let cachedDoc = cachedDocuments[pdf.url] {
            let clamped = DuoFoldEscalationPlanner.clampedPDFPage(page, pageCount: cachedDoc.pageCount)
            pageExcerpt = cachedDoc.page(at: clamped - 1)?.string
        }
        viewModel.insertPDFQuoteIntoComposer(
            documentTitle: pdf.title,
            page: page,
            selectedText: selected.isEmpty ? nil : selected,
            pageExcerpt: pageExcerpt
        )
        // 引用插入后清空待引用缓冲与 PDFView 选区，防止再次点击重复插入同一段选中文本。
        if !selected.isEmpty {
            coordinator.pdfSelectedText = DuoPDFQuotePolicy.selectionBufferAfterInsert
            selectionPage = nil
            selectionClearToken &+= 1
        }
        onQuoteInserted?()
    }

    private func handleImportedPDF(_ result: Result<[URL], Error>) {
        importError = nil
        switch result {
        case .failure(let error):
            importError = error.localizedDescription
        case .success(let urls):
            guard let sourceURL = urls.first else { return }
            isLoadingDocument = true
            Task { @MainActor in
                defer { isLoadingDocument = false }
                do {
                    let imported = try await DuoPDFDocumentLoader.importAndParse(from: sourceURL)
                    if imported.isLocked {
                        importError = "该 PDF 受口令加密保护，无法直接阅读"
                        return
                    }
                    guard let doc = imported.document else {
                        importError = "无法解析该 PDF 文件"
                        return
                    }
                    cacheDocument(doc, for: imported.target.url)
                    detectedPageCount = imported.target.totalPages
                    coordinator.selectPDF(imported.target, page: 1)
                } catch {
                    importError = "读取 PDF 失败：\(error.localizedDescription)"
                }
            }
        }
    }
}

// MARK: - PDF 选区引用页码与防重复插入策略（纯值，可单测）

enum DuoPDFQuotePolicy {
    /// 引用插入后的待引用选区缓冲（清空）。
    static let selectionBufferAfterInsert = ""

    /// 引用页码：优先取选区真实所在页，缺失时退回当前视口页码；统一夹取到 `1...pageCount`。
    static func resolvedQuotePage(selectionPage: Int?, viewportPage: Int, pageCount: Int) -> Int {
        let preferred = selectionPage ?? viewportPage
        return DuoFoldEscalationPlanner.clampedPDFPage(preferred, pageCount: max(1, pageCount))
    }
}

/// 「引用到输入框」防连点护栏：`debounceInterval` 内的重复点击直接忽略。
struct DuoPDFQuoteInsertionGuard: Equatable, Sendable {
    static let debounceInterval: TimeInterval = 0.8

    private(set) var lastInsertedAt: Date?

    init(lastInsertedAt: Date? = nil) {
        self.lastInsertedAt = lastInsertedAt
    }

    mutating func shouldInsert(now: Date = Date()) -> Bool {
        if let last = lastInsertedAt {
            let elapsed = now.timeIntervalSince(last)
            if elapsed >= 0 && elapsed < Self.debounceInterval {
                return false
            }
        }
        lastInsertedAt = now
        return true
    }
}

// MARK: - 大页数 PDF 内存缓存淘汰策略、目录大纲与全文检索辅助（纯值/纯函数，可单测）

/// 大页数 PDF 内存预算与 LRU 淘汰策略：
/// 同时受最大缓存文档数（默认 6 份）与总页数预算（默认 400 页）约束，始终保留当前活跃文档。
enum DuoPDFCachePolicy {
    static let defaultMaxDocuments = 6
    static let defaultMaxTotalPages = 400

    /// 按最近使用顺序 `order`（索引 0 最新）与各文档页数计算需要淘汰的 URL 列表。
    static func urlsToEvict(
        order: [URL],
        pageCounts: [URL: Int],
        activeURL: URL?,
        maxDocuments: Int = defaultMaxDocuments,
        maxTotalPages: Int = defaultMaxTotalPages
    ) -> [URL] {
        let docCap = max(1, maxDocuments)
        let pageCap = max(1, maxTotalPages)
        var remaining = order
        var evicted: [URL] = []

        func totalPages() -> Int {
            remaining.reduce(0) { $0 + max(1, pageCounts[$1] ?? 1) }
        }

        while remaining.count > 1 && (remaining.count > docCap || totalPages() > pageCap) {
            guard let victimIdx = remaining.lastIndex(where: { $0 != activeURL }) else {
                break
            }
            evicted.append(remaining.remove(at: victimIdx))
        }
        return evicted
    }
}

/// 扁平化后的 PDF 目录大纲条目（1-based 页码 + 层级缩进深度）。
struct DuoPDFOutlineItem: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let title: String
    let pageNumber: Int
    let depth: Int

    init(id: String, title: String, pageNumber: Int, depth: Int) {
        self.id = id
        self.title = title
        self.pageNumber = max(1, pageNumber)
        self.depth = max(0, depth)
    }
}

enum DuoPDFOutlineExtractor {
    /// 递归展开 `PDFDocument.outlineRoot` 生成扁平可跳转目录项，兼容 `destination` 与 `PDFActionGoTo`。
    static func extract(
        from document: PDFDocument,
        maxDepth: Int = 4,
        maxItems: Int = 200
    ) -> [DuoPDFOutlineItem] {
        guard let root = document.outlineRoot, document.pageCount > 0 else { return [] }
        let safeDepth = max(0, maxDepth)
        let safeLimit = max(1, maxItems)
        var results: [DuoPDFOutlineItem] = []

        func walk(_ node: PDFOutline, depth: Int, pathPrefix: String) {
            guard results.count < safeLimit else { return }
            let childCount = node.numberOfChildren
            for idx in 0..<childCount {
                guard results.count < safeLimit else { break }
                guard let child = node.child(at: idx) else { continue }
                let itemPath = pathPrefix.isEmpty ? "\(idx)" : "\(pathPrefix).\(idx)"
                let rawLabel = child.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !rawLabel.isEmpty, let pageNumber = resolvePageNumber(for: child, in: document) {
                    results.append(DuoPDFOutlineItem(
                        id: "\(itemPath)-\(pageNumber)",
                        title: rawLabel,
                        pageNumber: pageNumber,
                        depth: depth
                    ))
                }
                if depth < safeDepth && child.numberOfChildren > 0 {
                    walk(child, depth: depth + 1, pathPrefix: itemPath)
                }
            }
        }

        walk(root, depth: 0, pathPrefix: "")
        return results
    }

    private static func resolvePageNumber(for outline: PDFOutline, in document: PDFDocument) -> Int? {
        let targetPage: PDFPage? = outline.destination?.page
            ?? (outline.action as? PDFActionGoTo)?.destination.page
        guard let page = targetPage else { return nil }
        let idx = document.index(for: page)
        guard idx >= 0 && idx < document.pageCount else { return nil }
        return idx + 1
    }
}

/// PDF 全文关键词检索命中条目。
struct DuoPDFSearchMatch: Identifiable {
    let id: Int
    let pageNumber: Int
    let snippet: String
    let selection: PDFSelection
}

enum DuoPDFSearchEngine {
    /// 在已加载的 `PDFDocument` 中执行大小写不敏感关键词检索，返回带 1-based 页码与上下文摘要的命中列表。
    static func search(
        query: String,
        in document: PDFDocument,
        maxMatches: Int = 200
    ) -> [DuoPDFSearchMatch] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, document.pageCount > 0 else { return [] }
        let cap = max(1, maxMatches)
        let rawSelections = document.findString(trimmed, withOptions: [.caseInsensitive])
        var pageTextCache: [Int: String] = [:]
        var results: [DuoPDFSearchMatch] = []
        results.reserveCapacity(min(rawSelections.count, cap))

        for selection in rawSelections.prefix(cap) {
            guard let page = selection.pages.first else { continue }
            let idx = document.index(for: page)
            guard idx >= 0 && idx < document.pageCount else { continue }
            let pageNumber = idx + 1
            let pageText: String
            if let cached = pageTextCache[pageNumber] {
                pageText = cached
            } else {
                let extracted = page.string ?? ""
                pageTextCache[pageNumber] = extracted
                pageText = extracted
            }
            let matchStr = selection.string ?? trimmed
            let snippet = buildSnippet(pageText: pageText, matchText: matchStr)
            results.append(DuoPDFSearchMatch(
                id: results.count,
                pageNumber: pageNumber,
                snippet: snippet,
                selection: selection
            ))
        }
        return results
    }

    /// 环形上下跳转索引计算（支持空结果返回 nil、正向/逆向边界回绕）。
    static func nextIndex(current: Int?, total: Int, step: Int) -> Int? {
        guard total > 0 else { return nil }
        guard let current else {
            return step >= 0 ? 0 : total - 1
        }
        let raw = (current + step) % total
        return raw >= 0 ? raw : raw + total
    }

    /// 从整页文本中截取命中词前后语境单行摘要。
    static func buildSnippet(pageText: String, matchText: String, maxLength: Int = 72) -> String {
        let normalizedPage = pageText
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let normalizedMatch = matchText
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !normalizedPage.isEmpty else { return normalizedMatch }
        guard !normalizedMatch.isEmpty,
              let range = normalizedPage.range(of: normalizedMatch, options: [.caseInsensitive, .diacriticInsensitive]) else {
            return String(normalizedPage.prefix(max(12, maxLength)))
        }
        let radius = max(12, (maxLength - normalizedMatch.count) / 2)
        let start = normalizedPage.index(range.lowerBound, offsetBy: -radius, limitedBy: normalizedPage.startIndex) ?? normalizedPage.startIndex
        let end = normalizedPage.index(range.upperBound, offsetBy: radius, limitedBy: normalizedPage.endIndex) ?? normalizedPage.endIndex
        let prefixEllipsis = start > normalizedPage.startIndex ? "…" : ""
        let suffixEllipsis = end < normalizedPage.endIndex ? "…" : ""
        return "\(prefixEllipsis)\(normalizedPage[start..<end])\(suffixEllipsis)"
    }
}
