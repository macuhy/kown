import SwiftUI
import PDFKit
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - 跨平台 PDFKit.PDFView 封装

#if os(macOS)
/// macOS 端基于 `PDFKit.PDFView` 的原生 PDF 渲染视图：支持 1-based 精准跳页、缩放同步与选中文本回传。
struct PDFKitCanvasView: NSViewRepresentable {
    let url: URL
    let targetPage: Int
    let zoomScale: CGFloat
    let autoScales: Bool
    var onDocumentLoaded: ((Int) -> Void)?
    var onPageChanged: ((Int) -> Void)?
    var onSelectionChanged: ((String) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onDocumentLoaded: onDocumentLoaded,
            onPageChanged: onPageChanged,
            onSelectionChanged: onSelectionChanged
        )
    }

    func makeNSView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.displaysPageBreaks = true
        pdfView.autoScales = autoScales
        pdfView.backgroundColor = NSColor.controlBackgroundColor
        context.coordinator.attach(to: pdfView)
        applyState(to: pdfView, coordinator: context.coordinator)
        return pdfView
    }

    func updateNSView(_ pdfView: PDFView, context: Context) {
        context.coordinator.onDocumentLoaded = onDocumentLoaded
        context.coordinator.onPageChanged = onPageChanged
        context.coordinator.onSelectionChanged = onSelectionChanged
        applyState(to: pdfView, coordinator: context.coordinator)
    }

    private func applyState(to pdfView: PDFView, coordinator: Coordinator) {
        if coordinator.loadedURL != url {
            coordinator.loadedURL = url
            let doc = PDFDocument(url: url)
            pdfView.document = doc
            coordinator.lastAppliedPage = nil
            if let doc {
                let total = max(1, doc.pageCount)
                Task { @MainActor in
                    coordinator.onDocumentLoaded?(total)
                }
            }
        }

        if let doc = pdfView.document, doc.pageCount > 0 {
            let clamped = DuoFoldEscalationPlanner.clampedPDFPage(targetPage, pageCount: doc.pageCount)
            let currentIdx = pdfView.currentPage.map { doc.index(for: $0) + 1 }
            if coordinator.lastAppliedPage != clamped && currentIdx != clamped,
               let page = doc.page(at: clamped - 1) {
                coordinator.isProgrammaticNavigation = true
                coordinator.lastAppliedPage = clamped
                pdfView.go(to: page)
                coordinator.isProgrammaticNavigation = false
            }
        }

        if autoScales {
            if !pdfView.autoScales {
                pdfView.autoScales = true
            }
            let fit = pdfView.scaleFactorForSizeToFit
            if fit.isFinite && fit > 0 && abs(pdfView.scaleFactor - fit) > 0.02 {
                pdfView.scaleFactor = fit
            }
        } else {
            pdfView.autoScales = false
            let minScale = max(0.25, pdfView.minScaleFactor)
            let maxScale = max(minScale, min(4.0, pdfView.maxScaleFactor))
            let targetScale = min(max(zoomScale, minScale), maxScale)
            if targetScale.isFinite && abs(pdfView.scaleFactor - targetScale) > 0.02 {
                pdfView.scaleFactor = targetScale
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var loadedURL: URL?
        var lastAppliedPage: Int?
        var isProgrammaticNavigation = false
        weak var pdfView: PDFView?
        var onDocumentLoaded: ((Int) -> Void)?
        var onPageChanged: ((Int) -> Void)?
        var onSelectionChanged: ((String) -> Void)?

        init(
            onDocumentLoaded: ((Int) -> Void)?,
            onPageChanged: ((Int) -> Void)?,
            onSelectionChanged: ((String) -> Void)?
        ) {
            self.onDocumentLoaded = onDocumentLoaded
            self.onPageChanged = onPageChanged
            self.onSelectionChanged = onSelectionChanged
        }

        func attach(to view: PDFView) {
            pdfView = view
            let nc = NotificationCenter.default
            nc.addObserver(self, selector: #selector(handlePageChanged(_:)), name: .PDFViewPageChanged, object: view)
            nc.addObserver(self, selector: #selector(handleSelectionChanged(_:)), name: .PDFViewSelectionChanged, object: view)
        }

        @objc private func handlePageChanged(_ note: Notification) {
            guard !isProgrammaticNavigation,
                  let view = pdfView,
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
            let selected = view.currentSelection?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            Task { @MainActor [weak self] in
                self?.onSelectionChanged?(selected)
            }
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }
    }
}
#else
/// iOS 端基于 `PDFKit.PDFView` 的原生 PDF 渲染视图：支持 1-based 精准跳页、缩放同步与选中文本回传。
struct PDFKitCanvasView: UIViewRepresentable {
    let url: URL
    let targetPage: Int
    let zoomScale: CGFloat
    let autoScales: Bool
    var onDocumentLoaded: ((Int) -> Void)?
    var onPageChanged: ((Int) -> Void)?
    var onSelectionChanged: ((String) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onDocumentLoaded: onDocumentLoaded,
            onPageChanged: onPageChanged,
            onSelectionChanged: onSelectionChanged
        )
    }

    func makeUIView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.displaysPageBreaks = true
        pdfView.autoScales = autoScales
        pdfView.backgroundColor = .secondarySystemBackground
        context.coordinator.attach(to: pdfView)
        applyState(to: pdfView, coordinator: context.coordinator)
        return pdfView
    }

    func updateUIView(_ pdfView: PDFView, context: Context) {
        context.coordinator.onDocumentLoaded = onDocumentLoaded
        context.coordinator.onPageChanged = onPageChanged
        context.coordinator.onSelectionChanged = onSelectionChanged
        applyState(to: pdfView, coordinator: context.coordinator)
    }

    private func applyState(to pdfView: PDFView, coordinator: Coordinator) {
        if coordinator.loadedURL != url {
            coordinator.loadedURL = url
            let doc = PDFDocument(url: url)
            pdfView.document = doc
            coordinator.lastAppliedPage = nil
            if let doc {
                let total = max(1, doc.pageCount)
                Task { @MainActor in
                    coordinator.onDocumentLoaded?(total)
                }
            }
        }

        if let doc = pdfView.document, doc.pageCount > 0 {
            let clamped = DuoFoldEscalationPlanner.clampedPDFPage(targetPage, pageCount: doc.pageCount)
            let currentIdx = pdfView.currentPage.map { doc.index(for: $0) + 1 }
            if coordinator.lastAppliedPage != clamped && currentIdx != clamped,
               let page = doc.page(at: clamped - 1) {
                coordinator.isProgrammaticNavigation = true
                coordinator.lastAppliedPage = clamped
                pdfView.go(to: page)
                coordinator.isProgrammaticNavigation = false
            }
        }

        if autoScales {
            if !pdfView.autoScales {
                pdfView.autoScales = true
            }
            let fit = pdfView.scaleFactorForSizeToFit
            if fit.isFinite && fit > 0 && abs(pdfView.scaleFactor - fit) > 0.02 {
                pdfView.scaleFactor = fit
            }
        } else {
            pdfView.autoScales = false
            let minScale = max(0.25, pdfView.minScaleFactor)
            let maxScale = max(minScale, min(4.0, pdfView.maxScaleFactor))
            let targetScale = min(max(zoomScale, minScale), maxScale)
            if targetScale.isFinite && abs(pdfView.scaleFactor - targetScale) > 0.02 {
                pdfView.scaleFactor = targetScale
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var loadedURL: URL?
        var lastAppliedPage: Int?
        var isProgrammaticNavigation = false
        weak var pdfView: PDFView?
        var onDocumentLoaded: ((Int) -> Void)?
        var onPageChanged: ((Int) -> Void)?
        var onSelectionChanged: ((String) -> Void)?

        init(
            onDocumentLoaded: ((Int) -> Void)?,
            onPageChanged: ((Int) -> Void)?,
            onSelectionChanged: ((String) -> Void)?
        ) {
            self.onDocumentLoaded = onDocumentLoaded
            self.onPageChanged = onPageChanged
            self.onSelectionChanged = onSelectionChanged
        }

        func attach(to view: PDFView) {
            pdfView = view
            let nc = NotificationCenter.default
            nc.addObserver(self, selector: #selector(handlePageChanged(_:)), name: .PDFViewPageChanged, object: view)
            nc.addObserver(self, selector: #selector(handleSelectionChanged(_:)), name: .PDFViewSelectionChanged, object: view)
        }

        @objc private func handlePageChanged(_ note: Notification) {
            guard !isProgrammaticNavigation,
                  let view = pdfView,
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
            let selected = view.currentSelection?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            Task { @MainActor [weak self] in
                self?.onSelectionChanged?(selected)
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
/// 支持 1-based 页码精准跳转、前后翻页栏、缩放调节、多文档切换与「将当前页/选中文本引用到输入框追问」。
struct PDFWorkbenchView: View {
    @Bindable var viewModel: AppViewModel
    @Bindable var coordinator: DuoWorkbenchCoordinator
    var onQuoteInserted: (() -> Void)? = nil

    @State private var showFileImporter = false
    @State private var importError: String?
    @State private var showJumpField = false
    @State private var pageJumpInput = ""
    @State private var detectedPageCount: Int?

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
        VStack(spacing: 0) {
            documentBar
            Divider()
            if let activePDF = coordinator.activePDF {
                PDFKitCanvasView(
                    url: activePDF.url,
                    targetPage: coordinator.currentPDFPage,
                    zoomScale: coordinator.pdfZoomScale,
                    autoScales: coordinator.pdfAutoScales,
                    onDocumentLoaded: { total in
                        detectedPageCount = total
                        if activePDF.totalPages != total {
                            let updated = DuoPDFDocumentTarget(
                                id: activePDF.id,
                                title: activePDF.title,
                                url: activePDF.url,
                                totalPages: total
                            )
                            coordinator.activePDF = updated
                        }
                        coordinator.setPDFPage(coordinator.currentPDFPage, totalPages: total)
                    },
                    onPageChanged: { newPage in
                        coordinator.setPDFPage(newPage, totalPages: effectiveTotalPages)
                    },
                    onSelectionChanged: { selected in
                        coordinator.pdfSelectedText = selected
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                pageAndZoomToolbar(for: activePDF)
                Divider()
                quoteActionBar(for: activePDF)
            } else {
                emptyPDFState
            }
        }
        .onAppear {
            if coordinator.activePDF == nil, let first = viewModel.latestAttachedPDFTarget() {
                coordinator.selectPDF(first)
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.pdf],
            allowsMultipleSelection: false
        ) { result in
            handleImportedPDF(result)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("kown.pdfWorkbench")
    }

    // MARK: - 顶部文档选择与导入栏

    private var documentBar: some View {
        HStack(spacing: 8) {
            if let active = coordinator.activePDF {
                if availablePDFs.count > 1 {
                    Menu {
                        ForEach(availablePDFs) { doc in
                            Button {
                                detectedPageCount = nil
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
                        .frame(minHeight: 32)
                        .background(Color.platformControlBackground.opacity(0.65), in: Capsule())
                    }
                    #if os(macOS)
                    .menuStyle(.borderlessButton)
                    #endif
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
                }
            } else {
                Label("选择 PDF 对照阅读", systemImage: "doc.richtext")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 6)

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
            .accessibilityIdentifier("kown.pdfOpenButton")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: - 翻页、精准跳页与缩放栏

    private func pageAndZoomToolbar(for pdf: DuoPDFDocumentTarget) -> some View {
        let side = iPhoneDuoChromeMetrics.findControlButtonSide
        let total = effectiveTotalPages
        let current = DuoFoldEscalationPlanner.clampedPDFPage(coordinator.currentPDFPage, pageCount: total)
        let zoomPercent = Int((coordinator.pdfZoomScale * 100).rounded())

        return VStack(spacing: 6) {
            HStack(spacing: 6) {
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
                } label: {
                    Text("第 \(current) / \(total) 页")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 10)
                        .frame(minHeight: side)
                        .background(Color.platformControlBackground.opacity(0.65), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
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

                Spacer(minLength: 4)

                // 缩放控制
                HStack(spacing: 4) {
                    Button {
                        coordinator.pdfAutoScales = false
                        coordinator.pdfZoomScale = max(0.5, coordinator.pdfZoomScale - 0.2)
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
                        coordinator.pdfAutoScales = true
                        coordinator.pdfZoomScale = 1.0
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
                        coordinator.pdfAutoScales = false
                        coordinator.pdfZoomScale = min(3.0, coordinator.pdfZoomScale + 0.2)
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
            }

            if showJumpField {
                HStack(spacing: 8) {
                    Text("跳至页码 (1-\(total))")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("页码", text: $pageJumpInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospacedDigit())
                        .frame(width: 72)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                        .onSubmit { commitPageJump() }
                    Button("跳转") {
                        commitPageJump()
                    }
                    .font(.caption.weight(.bold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial)
    }

    // MARK: - 引用当前页 / 选中文本追问栏

    private func quoteActionBar(for pdf: DuoPDFDocumentTarget) -> some View {
        let hasSelection = !coordinator.pdfSelectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let current = DuoFoldEscalationPlanner.clampedPDFPage(coordinator.currentPDFPage, pageCount: effectiveTotalPages)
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
                            detectedPageCount = nil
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

    // MARK: - 动作辅助

    private func commitPageJump() {
        let trimmed = pageJumpInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parsed = Int(trimmed) {
            coordinator.setPDFPage(parsed, totalPages: effectiveTotalPages)
        }
        withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
            showJumpField = false
        }
    }

    private func insertQuote(from pdf: DuoPDFDocumentTarget, page: Int) {
        let selected = coordinator.pdfSelectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        var pageExcerpt: String? = nil
        if selected.isEmpty, let doc = PDFDocument(url: pdf.url) {
            let clamped = DuoFoldEscalationPlanner.clampedPDFPage(page, pageCount: doc.pageCount)
            pageExcerpt = doc.page(at: clamped - 1)?.string
        }
        viewModel.insertPDFQuoteIntoComposer(
            documentTitle: pdf.title,
            page: page,
            selectedText: selected.isEmpty ? nil : selected,
            pageExcerpt: pageExcerpt
        )
        onQuoteInserted?()
    }

    private func handleImportedPDF(_ result: Result<[URL], Error>) {
        importError = nil
        switch result {
        case .failure(let error):
            importError = error.localizedDescription
        case .success(let urls):
            guard let sourceURL = urls.first else { return }
            let accessed = sourceURL.startAccessingSecurityScopedResource()
            defer {
                if accessed { sourceURL.stopAccessingSecurityScopedResource() }
            }
            do {
                let cacheDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("kown-pdf-workbench", isDirectory: true)
                try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
                let cachedURL = cacheDir.appendingPathComponent("\(UUID().uuidString)-\(sourceURL.lastPathComponent)")
                let data = try Data(contentsOf: sourceURL)
                try data.write(to: cachedURL, options: .atomic)

                guard let doc = PDFDocument(url: cachedURL) else {
                    importError = "无法解析该 PDF 文件"
                    return
                }
                if doc.isLocked {
                    importError = "该 PDF 受口令加密保护，无法直接阅读"
                    return
                }
                let target = DuoPDFDocumentTarget(
                    title: sourceURL.lastPathComponent,
                    url: cachedURL,
                    totalPages: max(1, doc.pageCount)
                )
                detectedPageCount = max(1, doc.pageCount)
                coordinator.selectPDF(target, page: 1)
            } catch {
                importError = "读取 PDF 失败：\(error.localizedDescription)"
            }
        }
    }
}
