import SwiftUI

/// 底部停靠式「双人播客简报（Audio Overview）」迷你播放条：
/// 支持播放/暂停、倍速切换、章节快速跳转、进度拖拽以及展开逐句同步文稿视图。
struct PodcastPlayerBarView: View {
    @ObservedObject var controller: PodcastPlayerController = .shared
    var onOpenTranscript: (() -> Void)? = nil

    @State private var showStudioSheet = false

    var body: some View {
        Group {
            if controller.isGenerating {
                generatingBar
            } else if let episode = controller.currentEpisode {
                activePlayerBar(episode)
            }
        }
        .sheet(isPresented: $showStudioSheet) {
            PodcastStudioSheet(controller: controller)
        }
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
            HStack(spacing: 10) {
                Button {
                    controller.togglePlayPause()
                } label: {
                    Image(systemName: controller.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.title2)
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 2) {
                    Text(episode.title)
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                    if let ch = controller.currentChapter() {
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
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)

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
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }

                // 展开逐句同步文稿
                Button {
                    if let onOpenTranscript {
                        onOpenTranscript()
                    } else {
                        showStudioSheet = true
                    }
                } label: {
                    Label("文稿", systemImage: "text.alignleft")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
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
        VStack(spacing: 0) {
            // 章节胶囊跳转条
            if !episode.chapters.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(episode.chapters) { chapter in
                            let isCurrent = controller.currentChapter()?.id == chapter.id
                            Button {
                                controller.jumpToChapter(chapter)
                            } label: {
                                HStack(spacing: 4) {
                                    Text(formatTime(chapter.startTime))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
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
                        }
                        Button {
                            Platform.revealInExplorer(PodcastStudioService.audioURL(for: episode))
                        } label: {
                            Label("定位 .m4a", systemImage: "folder")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
                Divider()
            }

            // 逐句同步高亮文稿
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if !episode.summary.isEmpty {
                            Text(episode.summary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.platformControlBackground.opacity(0.6),
                                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        ForEach(episode.timedLines) { line in
                            let isActive = controller.activeLineIndex == line.index
                            transcriptRow(line, isActive: isActive)
                                .id(line.index)
                                .onTapGesture {
                                    controller.jumpToLine(line)
                                }
                        }
                    }
                    .padding(16)
                }
                .onChange(of: controller.activeLineIndex) { _, newIdx in
                    guard let idx = newIdx else { return }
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

    private func transcriptRow(_ line: PodcastTimedLine, isActive: Bool) -> some View {
        let hostTint: Color = line.speaker == .hostA ? .blue : .purple
        return VStack(alignment: .leading, spacing: 4) {
            if let chapter = line.chapterTitle {
                Text(chapter)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .padding(.top, 6)
            }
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
            .background(
                isActive ? hostTint.opacity(0.10) : Color.platformControlBackground.opacity(0.45),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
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
