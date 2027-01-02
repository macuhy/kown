import SwiftUI

/// 底部停靠式 / 全局悬浮式「双人播客简报（Audio Overview）」迷你播放条：
/// 支持播放/暂停、倍速切换、章节快速跳转、进度拖拽以及展开逐句同步文稿视图；
/// `compactFloating: true` 提供单行 48pt 高、全 44×44pt 触控热区的全局悬浮迷你条形态（350pt 外屏零挤压）。
struct PodcastPlayerBarView: View {
    @ObservedObject var controller: PodcastPlayerController = .shared
    var compactFloating: Bool = false
    var onOpenTranscript: (() -> Void)? = nil
    var onDismiss: (() -> Void)? = nil

    @Environment(\.duoLayoutContext) private var duoContext
    @State private var showStudioSheet = false

    private var buttonSide: CGFloat { iPhoneDuoChromeMetrics.headerButtonSide }

    private var progressFraction: Double {
        guard controller.duration > 0 else { return 0 }
        return min(1, max(0, controller.currentTime / controller.duration))
    }

    var body: some View {
        Group {
            if controller.isGenerating {
                generatingBar
            } else if let episode = controller.currentEpisode {
                if compactFloating {
                    compactFloatingBar(episode)
                } else {
                    activePlayerBar(episode)
                }
            }
        }
        .sheet(isPresented: $showStudioSheet) {
            PodcastStudioSheet(controller: controller)
        }
    }

    private func handleOpenTranscript() {
        if let onOpenTranscript {
            onOpenTranscript()
        } else {
            showStudioSheet = true
        }
    }

    private func handleDismiss() {
        if let onDismiss {
            onDismiss()
        } else {
            controller.dismissPlayer()
        }
    }

    /// 全局悬浮迷你播客条（单行 48pt 高 + 细进度条 + 全 44×44pt 热区，外屏 350pt 仅留播放/标题/关闭防挤压）。
    private func compactFloatingBar(_ episode: PodcastEpisode) -> some View {
        let isOuterNarrow = duoContext.isOuterCompact
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button {
                    controller.togglePlayPause()
                } label: {
                    Image(systemName: controller.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: buttonSide, height: buttonSide)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(controller.isPlaying ? "暂停播客" : "播放播客")
                .accessibilityIdentifier("kown.podcastMiniPlayPause")

                Button {
                    handleOpenTranscript()
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(episode.title)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        HStack(spacing: 4) {
                            if let ch = controller.currentChapter() {
                                Text(ch.title)
                                    .lineLimit(1)
                            }
                            Text("· \(formatTime(controller.currentTime))/\(formatTime(controller.duration))")
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: buttonSide, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("展开双人播客文稿：\(episode.title)")
                .accessibilityIdentifier("kown.podcastMiniOpenTranscript")

                if !isOuterNarrow {
                    Button {
                        controller.cyclePlaybackRate()
                    } label: {
                        Text(formatRate(controller.playbackRate))
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .padding(.horizontal, 8)
                            .frame(minWidth: buttonSide, minHeight: buttonSide)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("切换播放倍速，当前 \(formatRate(controller.playbackRate))")

                    Button {
                        handleOpenTranscript()
                    } label: {
                        Image(systemName: "text.alignleft")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: buttonSide, height: buttonSide)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("展开文稿")
                }

                Button {
                    handleDismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: buttonSide, height: buttonSide)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭播客播放器")
                .accessibilityIdentifier("kown.podcastMiniDismiss")
            }
            .padding(.horizontal, 6)
            .frame(minHeight: 48)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.primary.opacity(0.08))
                    Rectangle()
                        .fill(Color.accentColor)
                        .frame(width: max(0, geo.size.width * progressFraction))
                }
            }
            .frame(height: 2)
        }
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("kown.podcastFloatingMiniBar")
    }

    private var generatingBar: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            VStack(alignment: .leading, spacing: 2) {
                Text("正在制作双人播客简报…")
                    .font(.caption.weight(.semibold))
                Text(stageDescription)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.platformControlBackground,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
        }
    }

    private func activePlayerBar(_ episode: PodcastEpisode) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    controller.togglePlayPause()
                } label: {
                    Image(systemName: controller.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.title2)
                        .foregroundStyle(Color.accentColor)
                        .frame(minWidth: buttonSide, minHeight: buttonSide)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(controller.isPlaying ? "暂停播客" : "播放播客")

                VStack(alignment: .leading, spacing: 2) {
                    Text(episode.title)
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                    if let line = controller.activeLine {
                        Text("\(line.speakerName)：\(line.text)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else if let ch = controller.currentChapter() {
                        Text(ch.title)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                // 倍速按钮
                Button {
                    controller.cyclePlaybackRate()
                } label: {
                    Text(formatRate(controller.playbackRate))
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .padding(.horizontal, 8)
                        .frame(minWidth: buttonSide, minHeight: buttonSide)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("切换倍速，当前 \(formatRate(controller.playbackRate))")

                // 章节菜单
                if episode.chapters.count > 1 {
                    Menu {
                        ForEach(episode.chapters) { chapter in
                            Button {
                                controller.jumpToChapter(chapter)
                            } label: {
                                Text("\(formatTime(chapter.startTime))  \(chapter.title)")
                            }
                        }
                    } label: {
                        Image(systemName: "list.bullet.indent")
                            .font(.callout)
                            .frame(minWidth: buttonSide, minHeight: buttonSide)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .accessibilityLabel("章节跳转")
                }

                // 展开逐句同步文稿
                Button {
                    handleOpenTranscript()
                } label: {
                    Label("文稿", systemImage: "text.alignleft")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .frame(minHeight: buttonSide)
                        .background(Color.platformControlBackground.opacity(0.8), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)

                if onDismiss != nil {
                    Button {
                        handleDismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                            .frame(minWidth: buttonSide, minHeight: buttonSide)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭播客播放器")
                }
            }

            HStack(spacing: 8) {
                Text(formatTime(controller.currentTime))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 36, alignment: .leading)

                Slider(
                    value: Binding(
                        get: { controller.currentTime },
                        set: { controller.seek(to: $0) }
                    ),
                    in: 0...max(controller.duration, 1)
                )
                .controlSize(.mini)

                Text(formatTime(controller.duration))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 36, alignment: .trailing)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.platformControlBackground,
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
        }
    }

    private var stageDescription: String {
        switch controller.generationStage {
        case .writingScript:
            return "编排双主播对谈剧本与章节…"
        case .synthesizingAudio(let done, let total):
            return "并发合成双音色语音片段（\(done)/\(total)）…"
        case .composingM4A:
            return "AVMutableComposition 无损拼接气口并导出 .m4a…"
        case .finished, nil:
            return "准备播放…"
        }
    }

    private func formatRate(_ rate: Float) -> String {
        rate == Float(Int(rate)) ? "\(Int(rate))×" : String(format: "%.2g×", rate)
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - 双人播客完整工坊与逐句同步文稿 Sheet

struct PodcastStudioSheet: View {
    @ObservedObject var controller: PodcastPlayerController = .shared
    var viewModel: AppViewModel? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var autoFollowTranscript = true
    @State private var transcriptQuery = ""
    @State private var exportNotice: String?

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            if let err = controller.errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(err).font(.caption).frame(maxWidth: .infinity, alignment: .leading)
                    Button("关闭") { controller.errorMessage = nil }
                        .font(.caption)
                        .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.10))
            }
            Divider()

            if let episode = controller.currentEpisode {
                episodeDetail(episode)
            } else {
                emptyState
            }
        }
        #if os(macOS)
        .frame(minWidth: 680, idealWidth: 780, minHeight: 540, idealHeight: 620)
        #endif
    }

    private var headerBar: some View {
        let btnHeight = iPhoneDuoChromeMetrics.headerButtonSide
        let actionRow = HStack(spacing: 8) {
            if let vm = viewModel, let conv = vm.selectedConversation, !conv.turns.isEmpty {
                Button {
                    controller.generate(from: conv, using: vm)
                } label: {
                    Label("从当前对话生成", systemImage: "sparkles")
                        .font(.caption.weight(.semibold))
                        .frame(minHeight: iPhoneDuoChromeMetrics.findControlButtonSide)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(controller.isGenerating)
            }
            if let vm = viewModel, !vm.knowledgeFolders.isEmpty {
                Menu {
                    ForEach(vm.knowledgeFolders) { folder in
                        Button(folder.name) {
                            controller.generate(from: folder, using: vm)
                        }
                    }
                } label: {
                    Label("从知识库生成", systemImage: "books.vertical")
                        .font(.caption.weight(.semibold))
                        .frame(minHeight: iPhoneDuoChromeMetrics.findControlButtonSide)
                }
                .disabled(controller.isGenerating)
            }
            Button {
                dismiss()
            } label: {
                Text("完成")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 4)
                    .frame(minHeight: btnHeight)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("完成并关闭双人播客简报")
        }

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                Label("双人播客简报", systemImage: "waveform.circle.fill")
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                actionRow
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("双人播客简报", systemImage: "waveform.circle.fill")
                        .font(.headline)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Text("完成")
                            .font(.caption.weight(.semibold))
                            .frame(minHeight: btnHeight)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("完成并关闭双人播客简报")
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if let vm = viewModel, let conv = vm.selectedConversation, !conv.turns.isEmpty {
                            Button {
                                controller.generate(from: conv, using: vm)
                            } label: {
                                Label("从当前对话生成", systemImage: "sparkles")
                                    .font(.caption.weight(.semibold))
                                    .frame(minHeight: iPhoneDuoChromeMetrics.findControlButtonSide)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(controller.isGenerating)
                        }
                        if let vm = viewModel, !vm.knowledgeFolders.isEmpty {
                            Menu {
                                ForEach(vm.knowledgeFolders) { folder in
                                    Button(folder.name) {
                                        controller.generate(from: folder, using: vm)
                                    }
                                }
                            } label: {
                                Label("从知识库生成", systemImage: "books.vertical")
                                    .font(.caption.weight(.semibold))
                                    .frame(minHeight: iPhoneDuoChromeMetrics.findControlButtonSide)
                            }
                            .disabled(controller.isGenerating)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "mic.and.signal.meter")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text("一键将知识库文档、长对话或多模型辩论转为双人对谈播客")
                .font(.callout.weight(.semibold))
            Text("自动编排一捧一逗剧本、双音色并发合成并导出无损拼接的 .m4a 播客文件。")
                .font(.caption)
                .foregroundStyle(.secondary)
            if controller.isGenerating {
                PodcastPlayerBarView(controller: controller)
                    .padding(.horizontal, 24)
            }
            Spacer()
        }
        .padding(24)
    }

    private func episodeDetail(_ episode: PodcastEpisode) -> some View {
        let filteredLines = PodcastStudioService.filterTimedLines(
            query: transcriptQuery,
            in: episode.timedLines
        )
        return VStack(spacing: 0) {
            // 章节胶囊跳转条（随播放自动滚动高亮当前章节）
            if !episode.chapters.isEmpty {
                ScrollViewReader { chapterProxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(episode.chapters.enumerated()), id: \.element.id) { idx, chapter in
                                let isCurrent = controller.activeChapterIndex == idx
                                Button {
                                    controller.jumpToChapter(chapter)
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(formatTime(chapter.startTime))
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(isCurrent ? Color.accentColor : .secondary)
                                        Text(chapter.title)
                                            .font(.caption.weight(.semibold))
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        isCurrent ? Color.accentColor.opacity(0.18) : Color.platformControlBackground,
                                        in: Capsule()
                                    )
                                }
                                .buttonStyle(.plain)
                                .id(chapter.id)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }
                    .onChange(of: controller.activeChapterIndex) { _, newIdx in
                        guard let idx = newIdx, episode.chapters.indices.contains(idx) else { return }
                        withAnimation(.easeOut(duration: 0.2)) {
                            chapterProxy.scrollTo(episode.chapters[idx].id, anchor: .center)
                        }
                    }
                }
                Divider()
            }

            // 逐句同步高亮文稿 + 搜索/跟随/导出控制栏
            ScrollViewReader { proxy in
                transcriptToolbar(for: episode, visibleCount: filteredLines.count, scrollProxy: proxy)
                Divider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if !episode.summary.isEmpty && transcriptQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(episode.summary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.platformControlBackground.opacity(0.6),
                                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        if filteredLines.isEmpty {
                            Text("未找到包含「\(transcriptQuery)」的播客文稿片段")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 90, alignment: .center)
                        } else {
                            ForEach(filteredLines) { line in
                                let isActive = controller.activeLineIndex == line.index
                                let progress = isActive ? PodcastStudioService.lineProgress(at: controller.currentTime, line: line) : 0
                                transcriptRow(line, isActive: isActive, lineProgress: progress)
                                    .id(line.index)
                                    .onTapGesture {
                                        controller.jumpToLine(line)
                                    }
                            }
                        }
                    }
                    .padding(16)
                }
                .onChange(of: controller.activeLineIndex) { _, newIdx in
                    guard autoFollowTranscript,
                          transcriptQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          let idx = newIdx else { return }
                    withAnimation(.easeOut(duration: 0.25)) {
                        proxy.scrollTo(idx, anchor: .center)
                    }
                }
            }

            Divider()
            PodcastPlayerBarView(controller: controller, onOpenTranscript: {})
                .padding(12)
        }
    }

    private func transcriptToolbar(
        for episode: PodcastEpisode,
        visibleCount: Int,
        scrollProxy: ScrollViewProxy
    ) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                TextField("搜索文稿关键词…", text: $transcriptQuery)
                    .textFieldStyle(.plain)
                    .font(.caption)
                if !transcriptQuery.isEmpty {
                    Text("\(visibleCount)/\(episode.timedLines.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Button {
                        transcriptQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Color.platformControlBackground.opacity(0.75), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            Button {
                autoFollowTranscript.toggle()
                if autoFollowTranscript, let idx = controller.activeLineIndex {
                    withAnimation(.easeOut(duration: 0.25)) {
                        scrollProxy.scrollTo(idx, anchor: .center)
                    }
                }
            } label: {
                Label(autoFollowTranscript ? "跟随" : "定位", systemImage: autoFollowTranscript ? "location.fill" : "location")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(autoFollowTranscript ? Color.accentColor : .secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(
                        autoFollowTranscript ? Color.accentColor.opacity(0.14) : Color.platformControlBackground,
                        in: Capsule()
                    )
            }
            .buttonStyle(.plain)
            .help(autoFollowTranscript ? "已开启自动跟随当前播报台词" : "点击开启自动跟随并定位当前台词")
            .accessibilityIdentifier("kown.podcastTranscriptFollowToggle")

            Menu {
                Button {
                    Platform.copyText(PodcastStudioService.exportTranscriptMarkdown(for: episode))
                    showExportNotice("已复制 Markdown 文稿")
                } label: {
                    Label("复制 Markdown 文稿", systemImage: "doc.text")
                }
                Button {
                    Platform.copyText(PodcastStudioService.exportSRT(for: episode))
                    showExportNotice("已复制 SRT 字幕")
                } label: {
                    Label("复制 SRT 字幕", systemImage: "captions.bubble")
                }
                Divider()
                Button {
                    Platform.revealInExplorer(PodcastStudioService.audioURL(for: episode))
                } label: {
                    Label("定位 .m4a 音频", systemImage: "folder")
                }
            } label: {
                Label(exportNotice ?? "导出", systemImage: exportNotice == nil ? "square.and.arrow.up" : "checkmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(exportNotice != nil ? .green : .primary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Color.platformControlBackground, in: Capsule())
            }
            #if os(macOS)
            .menuStyle(.borderlessButton)
            #else
            .buttonStyle(.plain)
            #endif
            .fixedSize()
            .accessibilityIdentifier("kown.podcastTranscriptExportMenu")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func showExportNotice(_ message: String) {
        exportNotice = message
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if exportNotice == message {
                exportNotice = nil
            }
        }
    }

    private func transcriptRow(_ line: PodcastTimedLine, isActive: Bool, lineProgress: Double = 0) -> some View {
        let hostTint: Color = line.speaker == .hostA ? .blue : .purple
        return VStack(alignment: .leading, spacing: 4) {
            if let chapter = line.chapterTitle {
                Text(chapter)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .padding(.top, 6)
            }
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 10) {
                    Text(line.speakerName)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(hostTint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(hostTint.opacity(0.14), in: Capsule())

                    VStack(alignment: .leading, spacing: 4) {
                        Text(line.text)
                            .font(.body)
                            .foregroundStyle(isActive ? .primary : .secondary)
                            .fontWeight(isActive ? .semibold : .regular)
                        Text("\(formatTime(line.startTime)) – \(formatTime(line.endTime))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(10)

                if isActive {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(hostTint.opacity(0.14))
                            Rectangle()
                                .fill(hostTint)
                                .frame(width: max(0, geo.size.width * min(1, max(0, lineProgress))))
                        }
                    }
                    .frame(height: 2.5)
                }
            }
            .background(
                isActive ? hostTint.opacity(0.10) : Color.platformControlBackground.opacity(0.45),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isActive ? hostTint.opacity(0.45) : Color.primary.opacity(0.06), lineWidth: 1)
            }
        }
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
