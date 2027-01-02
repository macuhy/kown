import Foundation
@preconcurrency import AVFoundation
#if os(iOS)
import MediaPlayer
#endif

// MARK: - 播客音频会话与锁屏元数据策略（纯函数，跨平台可直接单测）

/// 锁屏 / 控制中心 Now Playing 快照模型（跨平台纯值类型，供 iOS `MPNowPlayingInfoCenter` 与 macOS 单测共用）。
struct PodcastNowPlayingSnapshot: Equatable, Sendable {
    let title: String
    let artist: String
    let duration: TimeInterval
    let elapsedTime: TimeInterval
    let playbackRate: Float
    let isPlaying: Bool

    var effectiveNowPlayingRate: Double {
        isPlaying ? Double(playbackRate) : 0.0
    }
}

enum PodcastAudioSessionPolicy {
    /// 来电/Siri 打断结束后是否自动续播播客。
    static func shouldResumeAfterInterruption(
        ended: Bool,
        shouldResumeOption: Bool,
        wasPlayingBeforeInterruption: Bool
    ) -> Bool {
        ended && shouldResumeOption && wasPlayingBeforeInterruption
    }

    /// 音频输出路由变化（如拔出有线耳机、摘下/断开 AirPods）时是否应立即暂停防外放。
    static func shouldPauseForOldDeviceUnavailable(isOldDeviceUnavailable: Bool, isPlaying: Bool) -> Bool {
        isOldDeviceUnavailable && isPlaying
    }

    /// 组装锁屏 / 控制中心元数据；无当前剧集时返回 nil 表示清空 Now Playing。
    static func buildNowPlayingSnapshot(
        episode: PodcastEpisode?,
        currentChapterTitle: String?,
        duration: TimeInterval,
        currentTime: TimeInterval,
        playbackRate: Float,
        isPlaying: Bool
    ) -> PodcastNowPlayingSnapshot? {
        guard let episode else { return nil }
        let safeDuration = max(0, duration.isFinite ? duration : 0)
        let safeElapsed = max(0, min(currentTime.isFinite ? currentTime : 0, safeDuration > 0 ? safeDuration : max(0, currentTime)))
        let subtitle = (currentChapterTitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? currentChapterTitle!
            : "Kown 双人播客简报"
        return PodcastNowPlayingSnapshot(
            title: episode.title,
            artist: subtitle,
            duration: safeDuration,
            elapsedTime: safeElapsed,
            playbackRate: playbackRate,
            isPlaying: isPlaying
        )
    }
}

// MARK: - 双人播客简报数据模型

/// 双人播客角色：一捧（hostA 主讲引导）一逗（hostB 追问拆解/补刀）。
enum PodcastSpeaker: String, Codable, CaseIterable, Hashable, Sendable {
    case hostA
    case hostB

    var defaultDisplayName: String {
        switch self {
        case .hostA: return "林哲"
        case .hostB: return "苏瑶"
        }
    }

    var roleSubtitle: String {
        switch self {
        case .hostA: return "主讲"
        case .hostB: return "搭档"
        }
    }

    static func parse(_ raw: String) -> PodcastSpeaker {
        let norm = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if norm == "b" || norm == "hostb" || norm == "host_b"
            || norm.contains("host b") || norm.contains("搭档")
            || norm.contains("逗") || norm.contains("苏瑶") || norm.contains("嘉宾") {
            return .hostB
        }
        return .hostA
    }
}

/// 剧本里的单句对白。
struct PodcastScriptLine: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var speaker: PodcastSpeaker
    var speakerName: String
    var text: String
    /// 若本句开启新章节，则携带章节标题；否则为 nil。
    var chapterTitle: String?
    /// 本句说完后的气口静音时长（秒），默认 0.32s。
    var pauseAfterSeconds: Double

    init(id: UUID = UUID(),
         speaker: PodcastSpeaker,
         speakerName: String? = nil,
         text: String,
         chapterTitle: String? = nil,
         pauseAfterSeconds: Double = 0.32) {
        self.id = id
        self.speaker = speaker
        self.speakerName = speakerName ?? speaker.defaultDisplayName
        self.text = text
        self.chapterTitle = chapterTitle
        self.pauseAfterSeconds = max(0.10, min(1.5, pauseAfterSeconds))
    }
}

/// 结构化双人播客剧本。
struct PodcastScript: Codable, Hashable, Sendable {
    var title: String
    var summary: String
    var hostAName: String
    var hostBName: String
    var lines: [PodcastScriptLine]

    init(title: String,
         summary: String = "",
         hostAName: String = PodcastSpeaker.hostA.defaultDisplayName,
         hostBName: String = PodcastSpeaker.hostB.defaultDisplayName,
         lines: [PodcastScriptLine]) {
        self.title = title
        self.summary = summary
        self.hostAName = hostAName
        self.hostBName = hostBName
        self.lines = lines
    }
}

/// 合成完成后带精确时间戳的单句字幕。
struct PodcastTimedLine: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var index: Int
    var speaker: PodcastSpeaker
    var speakerName: String
    var text: String
    var chapterTitle: String?
    var startTime: TimeInterval
    var endTime: TimeInterval

    init(id: UUID = UUID(),
         index: Int,
         speaker: PodcastSpeaker,
         speakerName: String,
         text: String,
         chapterTitle: String? = nil,
         startTime: TimeInterval,
         endTime: TimeInterval) {
        self.id = id
        self.index = index
        self.speaker = speaker
        self.speakerName = speakerName
        self.text = text
        self.chapterTitle = chapterTitle
        self.startTime = startTime
        self.endTime = endTime
    }
}

/// 播客章节时间轴。
struct PodcastChapter: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var title: String
    var startTime: TimeInterval
    var endTime: TimeInterval
    var startLineIndex: Int

    init(id: UUID = UUID(),
         title: String,
         startTime: TimeInterval,
         endTime: TimeInterval,
         startLineIndex: Int) {
        self.id = id
        self.title = title
        self.startTime = startTime
        self.endTime = endTime
        self.startLineIndex = startLineIndex
    }
}

/// 一期已合成落盘的双人播客简报（`.m4a` + 章节 + 逐句同步文稿）。
struct PodcastEpisode: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var title: String
    var summary: String
    var audioFileName: String
    var duration: TimeInterval
    var chapters: [PodcastChapter]
    var timedLines: [PodcastTimedLine]
    var createdAt: Date

    init(id: UUID = UUID(),
         title: String,
         summary: String,
         audioFileName: String,
         duration: TimeInterval,
         chapters: [PodcastChapter],
         timedLines: [PodcastTimedLine],
         createdAt: Date = Date()) {
        self.id = id
        self.title = title
        self.summary = summary
        self.audioFileName = audioFileName
        self.duration = duration
        self.chapters = chapters
        self.timedLines = timedLines
        self.createdAt = createdAt
    }
}

/// 双人播客配音音色对。
struct PodcastVoicePair: Equatable, Sendable {
    var engine: TTSEngineKind
    var hostAVoice: String
    var hostBVoice: String
    var ratePercent: Int

    static func defaultPair(for engine: TTSEngineKind, ratePercent: Int = 0) -> PodcastVoicePair {
        switch engine {
        case .siliconflow:
            return PodcastVoicePair(engine: .siliconflow, hostAVoice: "alex", hostBVoice: "bella", ratePercent: ratePercent)
        case .xunfei:
            return PodcastVoicePair(engine: .xunfei, hostAVoice: "aisjiuxu", hostBVoice: "xiaoyan", ratePercent: ratePercent)
        case .system:
            let zhVoices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.lowercased().hasPrefix("zh") }
            let a = zhVoices.first?.identifier ?? ""
            let b = (zhVoices.count > 1 ? zhVoices[1].identifier : a)
            return PodcastVoicePair(engine: .system, hostAVoice: a, hostBVoice: b, ratePercent: ratePercent)
        }
    }
}

enum PodcastStudioError: LocalizedError, Equatable {
    case emptySource
    case noLLMProvider
    case invalidScriptJSON(String)
    case emptyScript
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptySource:               return "没有可用于生成播客的文本内容。"
        case .noLLMProvider:             return "需要先启用至少一个支持文本生成的模型（非 CLI）。"
        case .invalidScriptJSON(let m):  return "播客剧本 JSON 解析失败：\(m)"
        case .emptyScript:               return "模型生成的播客剧本为空。"
        case .exportFailed(let m):       return "播客音频拼接导出失败：\(m)"
        }
    }
}

// MARK: - 播客工坊核心服务（纯函数解析 + 并发 TTS + AVMutableComposition .m4a 拼接）

enum PodcastStudioService {

    /// 生成阶段进度描述。
    enum GenerationStage: Equatable, Sendable {
        case writingScript
        case synthesizingAudio(completed: Int, total: Int)
        case composingM4A
        case finished
    }

    // MARK: - 1. 素材抽取（知识库 / 长对话 / 多模型辩论）

    static func extractSourceMaterial(from folder: KnowledgeFolder, maxChars: Int = 18_000) -> String {
        var sections: [String] = ["# 资料夹：\(folder.name)"]
        for doc in folder.docs {
            let body = doc.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { continue }
            sections.append("## 文档：\(doc.name)\n\(body)")
        }
        return truncate(sections.joined(separator: "\n\n"), maxChars: maxChars)
    }

    static func extractSourceMaterial(from conversation: Conversation, maxChars: Int = 18_000) -> String {
        var sections: [String] = ["# 会话主题：\(conversation.title)（模式：\(conversation.mode.localizedDisplayName)）"]
        for (idx, turn) in conversation.turns.enumerated() {
            var block: [String] = ["## 第 \(idx + 1) 轮问题\n\(turn.prompt)"]
            if let rounds = turn.debateRounds, !rounds.isEmpty {
                for r in rounds {
                    block.append("### 辩论：\(r.title)")
                    for pid in r.panelOrder {
                        if let text = r.responses[pid], !text.isEmpty {
                            let name = turn.providerSnapshot[pid]?.displayName ?? "模型"
                            block.append("【\(name)】\(text)")
                        }
                    }
                }
            } else {
                for pid in turn.panelOrder {
                    if let text = turn.responses[pid], !text.isEmpty {
                        let name = turn.providerSnapshot[pid]?.displayName ?? "模型"
                        block.append("【\(name)】\(text)")
                    }
                }
            }
            if let chair = turn.chairSummary, !chair.isEmpty {
                block.append("【主席综合】\(chair)")
            }
            if let synth = turn.synthesizedConclusion?.text, !synth.isEmpty {
                block.append("【最优终稿】\(synth)")
            }
            sections.append(block.joined(separator: "\n"))
        }
        return truncate(sections.joined(separator: "\n\n"), maxChars: maxChars)
    }

    private static func truncate(_ text: String, maxChars: Int) -> String {
        guard text.count > maxChars, maxChars > 0 else { return text }
        return String(text.prefix(maxChars)) + "\n\n…（素材过长已截断）"
    }

    // MARK: - 2. 剧本生成 Prompt 与纯函数 JSON 解析（可单测）

    static func buildScriptPrompt(title: String,
                                  sourceMaterial: String,
                                  hostAName: String = PodcastSpeaker.hostA.defaultDisplayName,
                                  hostBName: String = PodcastSpeaker.hostB.defaultDisplayName)
        -> (system: String, user: String) {
        let system = """
        你是一名顶级科技与知识播客编剧（类似 NotebookLM Audio Overview）。
        请将用户提供的素材改写成两位主播「一捧一逗」的自然口语对谈剧本：
        - 主播 A（\(hostAName)）：主讲，负责梳理脉络、讲清核心观点与论据；
        - 主播 B（\(hostBName)）：搭档，负责提问、类比举例、犀利追问、点破分歧或反直觉细节。
        要求：
        1. 输出**严格 JSON**（不要任何额外解释文字），字段结构如下：
        {
          "title": "播客标题",
          "summary": "两句话简报摘要",
          "hostAName": "\(hostAName)",
          "hostBName": "\(hostBName)",
          "lines": [
            {
              "speaker": "hostA",
              "chapterTitle": "开场与核心问题",
              "text": "口语化对白内容，每句 25~90 字，适合朗读，不要出现 Markdown 符号",
              "pauseAfterSeconds": 0.35
            }
          ]
        }
        2. 总共 10~18 轮对白，划分 3~4 个清晰章节（仅在章节首句填写 chapterTitle，其余句省略或填 null）。
        3. 避免生硬念稿，加入自然的承接词与对话节奏。
        """
        let user = "请基于以下素材为《\(title)》创作一期双人播客对谈简报（仅输出 JSON）：\n\n\(sourceMaterial)"
        return (system, user)
    }

    /// 纯函数：从 LLM 原始输出（兼容 ```json 代码块包裹或前后杂音）解析结构化 `PodcastScript`。
    static func parseScriptJSON(_ raw: String, fallbackTitle: String = "双人播客简报") throws -> PodcastScript {
        let cleaned = extractJSONObjectString(from: raw)
        guard let data = cleaned.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PodcastStudioError.invalidScriptJSON("未找到合法 JSON 对象")
        }

        let title = (obj["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let summary = (obj["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hostA = (obj["hostAName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hostB = (obj["hostBName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedHostA = (hostA?.isEmpty == false) ? hostA! : PodcastSpeaker.hostA.defaultDisplayName
        let resolvedHostB = (hostB?.isEmpty == false) ? hostB! : PodcastSpeaker.hostB.defaultDisplayName

        guard let rawLines = obj["lines"] as? [[String: Any]] else {
            throw PodcastStudioError.invalidScriptJSON("缺少 lines 数组")
        }

        var lines: [PodcastScriptLine] = []
        for item in rawLines {
            guard let rawText = item["text"] as? String else { continue }
            let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }

            let speakerRaw = (item["speaker"] as? String) ?? "hostA"
            let speaker = PodcastSpeaker.parse(speakerRaw)
            let name = (item["speakerName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedName = (name?.isEmpty == false) ? name! : (speaker == .hostA ? resolvedHostA : resolvedHostB)
            let rawChapter = (item["chapterTitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let chapter = (rawChapter?.isEmpty == false) ? rawChapter : nil
            let pause: Double
            if let p = item["pauseAfterSeconds"] as? Double {
                pause = p
            } else if let p = item["pauseAfterSeconds"] as? Int {
                pause = Double(p)
            } else {
                pause = 0.32
            }

            lines.append(PodcastScriptLine(
                speaker: speaker,
                speakerName: resolvedName,
                text: text,
                chapterTitle: chapter,
                pauseAfterSeconds: pause
            ))
        }

        guard !lines.isEmpty else {
            throw PodcastStudioError.emptyScript
        }

        return PodcastScript(
            title: (title?.isEmpty == false) ? title! : fallbackTitle,
            summary: summary,
            hostAName: resolvedHostA,
            hostBName: resolvedHostB,
            lines: lines
        )
    }

    private static func extractJSONObjectString(from raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let fenceStart = s.range(of: "```json", options: .caseInsensitive) {
            s = String(s[fenceStart.upperBound...])
            if let fenceEnd = s.range(of: "```") {
                s = String(s[..<fenceEnd.lowerBound])
            }
        } else if let fenceStart = s.range(of: "```") {
            s = String(s[fenceStart.upperBound...])
            if let fenceEnd = s.range(of: "```") {
                s = String(s[..<fenceEnd.lowerBound])
            }
        }
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = s.firstIndex(of: "{"), let last = s.lastIndex(of: "}"), first <= last {
            return String(s[first...last])
        }
        return s
    }

    // MARK: - 3. 纯函数时间轴与章节计算（可单测）

    /// 根据每句对白的实测音频时长与句间气口静音，精确计算逐句时间轴与章节区间。
    static func computeTimeline(lines: [PodcastScriptLine],
                                clipDurations: [TimeInterval])
        -> (timedLines: [PodcastTimedLine], chapters: [PodcastChapter], totalDuration: TimeInterval) {
        var timedLines: [PodcastTimedLine] = []
        var chapters: [PodcastChapter] = []
        var cursor: TimeInterval = 0

        for (idx, line) in lines.enumerated() {
            let dur = idx < clipDurations.count ? max(0.05, clipDurations[idx]) : 1.0
            let start = cursor
            let end = start + dur

            if let chTitle = line.chapterTitle, !chTitle.isEmpty {
                if !chapters.isEmpty {
                    chapters[chapters.count - 1].endTime = start
                }
                chapters.append(PodcastChapter(
                    title: chTitle,
                    startTime: start,
                    endTime: end,
                    startLineIndex: idx
                ))
            }

            timedLines.append(PodcastTimedLine(
                id: line.id,
                index: idx,
                speaker: line.speaker,
                speakerName: line.speakerName,
                text: line.text,
                chapterTitle: line.chapterTitle,
                startTime: start,
                endTime: end
            ))

            let isLast = (idx == lines.count - 1)
            let pause = isLast ? 0 : max(0, line.pauseAfterSeconds)
            cursor = end + pause
        }

        if chapters.isEmpty, !timedLines.isEmpty {
            chapters.append(PodcastChapter(
                title: "完整简报",
                startTime: 0,
                endTime: cursor,
                startLineIndex: 0
            ))
        } else if !chapters.isEmpty {
            chapters[chapters.count - 1].endTime = cursor
        }

        return (timedLines, chapters, cursor)
    }

    /// 给定当前播放时间（秒），查找对应高亮的文稿句索引。
    static func activeLineIndex(at currentTime: TimeInterval, in timedLines: [PodcastTimedLine]) -> Int? {
        guard !timedLines.isEmpty else { return nil }
        if currentTime <= timedLines[0].startTime { return 0 }
        for (i, line) in timedLines.enumerated() {
            if currentTime >= line.startTime && currentTime < line.endTime {
                return i
            }
            if i + 1 < timedLines.count && currentTime >= line.endTime && currentTime < timedLines[i + 1].startTime {
                return i
            }
        }
        return timedLines.count - 1
    }

    /// 给定当前播放时间（秒），查找对应激活的章节索引。
    static func activeChapterIndex(at currentTime: TimeInterval, in chapters: [PodcastChapter]) -> Int? {
        guard !chapters.isEmpty else { return nil }
        if currentTime < chapters[0].startTime { return 0 }
        for (idx, ch) in chapters.enumerated() {
            if currentTime >= ch.startTime && currentTime < ch.endTime {
                return idx
            }
            if idx + 1 < chapters.count && currentTime >= ch.endTime && currentTime < chapters[idx + 1].startTime {
                return idx
            }
        }
        return chapters.count - 1
    }

    /// 计算当前播放位置在指定对白句内的进度（0.0...1.0）。
    static func lineProgress(at currentTime: TimeInterval, line: PodcastTimedLine) -> Double {
        let span = line.endTime - line.startTime
        guard span > 0 else { return currentTime >= line.startTime ? 1.0 : 0.0 }
        return min(1.0, max(0.0, (currentTime - line.startTime) / span))
    }

    /// 按关键词检索播客文稿（匹配对白内容、主播名与章节标题，空格分词 AND 逻辑）。
    static func filterTimedLines(query: String, in lines: [PodcastTimedLine]) -> [PodcastTimedLine] {
        let tokens = query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .map { String($0).lowercased() }
        guard !tokens.isEmpty else { return lines }
        return lines.filter { line in
            let haystack = "\(line.speakerName) \(line.chapterTitle ?? "") \(line.text)".lowercased()
            return tokens.allSatisfy { haystack.contains($0) }
        }
    }

    /// 将整期播客导出为结构化 Markdown 逐句文稿（含章节标题、时间戳与主播署名）。
    static func exportTranscriptMarkdown(for episode: PodcastEpisode) -> String {
        var lines: [String] = ["# \(episode.title)", ""]
        if !episode.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("> \(episode.summary.trimmingCharacters(in: .whitespacesAndNewlines))")
            lines.append("")
        }
        lines.append("- **总时长**：\(formatMMSS(episode.duration))")
        lines.append("- **章节数**：\(episode.chapters.count)")
        lines.append("- **对白句数**：\(episode.timedLines.count)")
        lines.append("")

        for line in episode.timedLines {
            if let ch = line.chapterTitle, !ch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.append("## [\(formatMMSS(line.startTime))] \(ch)")
                lines.append("")
            }
            lines.append("- **[\(formatMMSS(line.startTime))] \(line.speakerName)**：\(line.text)")
        }
        return lines.joined(separator: "\n")
    }

    /// 将整期播客导出为标准 SubRip（`.srt`）字幕格式，支持直接导入剪映 / Premiere / 播放器。
    static func exportSRT(for episode: PodcastEpisode) -> String {
        var blocks: [String] = []
        blocks.reserveCapacity(episode.timedLines.count)
        for (i, line) in episode.timedLines.enumerated() {
            let start = formatSRTTimestamp(line.startTime)
            let end = formatSRTTimestamp(max(line.endTime, line.startTime + 0.1))
            blocks.append("\(i + 1)\n\(start) --> \(end)\n\(line.speakerName)：\(line.text)")
        }
        return blocks.joined(separator: "\n\n")
    }

    static func formatMMSS(_ seconds: TimeInterval) -> String {
        let safe = seconds.isFinite ? max(0, seconds) : 0
        let total = Int(floor(safe))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    static func formatSRTTimestamp(_ seconds: TimeInterval) -> String {
        let safe = max(0, seconds.isFinite ? seconds : 0)
        let totalMillis = Int((safe * 1000).rounded())
        let ms = totalMillis % 1000
        let totalSec = totalMillis / 1000
        let s = totalSec % 60
        let m = (totalSec / 60) % 60
        let h = totalSec / 3600
        return String(format: "%02d:%02d:%02d,%03d", h, m, s, ms)
    }

    // MARK: - 4. AVMutableComposition 无损拼接气口静音并导出 .m4a

    /// 将多段音频文件按顺序拼接到单一 `AVMutableComposition`（片段之间保留气口静音），导出为 `.m4a`。
    static func composeM4A(clipURLs: [URL],
                           pausesAfter: [TimeInterval],
                           outputURL: URL) async throws -> (durations: [TimeInterval], totalDuration: TimeInterval) {
        guard !clipURLs.isEmpty else {
            throw PodcastStudioError.exportFailed("没有可拼接的音频片段")
        }

        let composition = AVMutableComposition()
        guard let audioTrack = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw PodcastStudioError.exportFailed("无法创建音频合成轨")
        }

        var cursor = CMTime.zero
        var durations: [TimeInterval] = []
        for (idx, clipURL) in clipURLs.enumerated() {
            let asset = AVURLAsset(url: clipURL)
            let duration = try await asset.load(.duration)
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            guard let sourceTrack = tracks.first, duration.seconds > 0 else {
                durations.append(0)
                continue
            }
            try audioTrack.insertTimeRange(
                CMTimeRange(start: .zero, duration: duration),
                of: sourceTrack,
                at: cursor
            )
            durations.append(duration.seconds)
            cursor = CMTimeAdd(cursor, duration)

            let isLast = (idx == clipURLs.count - 1)
            if !isLast {
                let pause = idx < pausesAfter.count ? max(0, pausesAfter[idx]) : 0.32
                if pause > 0 {
                    let gap = CMTime(seconds: pause, preferredTimescale: 600)
                    audioTrack.insertEmptyTimeRange(CMTimeRange(start: cursor, duration: gap))
                    cursor = CMTimeAdd(cursor, gap)
                }
            }
        }

        if FileManager.default.fileExists(atPath: outputURL.path) {
            try? FileManager.default.removeItem(at: outputURL)
        }
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else {
            throw PodcastStudioError.exportFailed("系统无法创建 M4A 导出会话")
        }
        do {
            try await exporter.export(to: outputURL, as: .m4a)
        } catch {
            throw PodcastStudioError.exportFailed(error.localizedDescription)
        }

        return (durations, cursor.seconds)
    }

    // MARK: - 5. 端到端一键生成播客

    @MainActor
    static var podcastDir: URL {
        let dir = Platform.syncedDataDir.appendingPathComponent("podcasts", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @MainActor
    static func audioURL(for episode: PodcastEpisode) -> URL {
        podcastDir.appendingPathComponent(episode.audioFileName)
    }

    /// 端到端流程：LLM 生成双人剧本 → 并发合成双音色片段 → `AVMutableComposition` 拼接导出 `.m4a` → 返回可播放 `PodcastEpisode`。
    static func generateEpisode(title: String,
                                sourceMaterial: String,
                                provider: ProviderConfig,
                                apiKey: String,
                                voicePair: PodcastVoicePair,
                                onStage: (@MainActor (GenerationStage) -> Void)? = nil) async throws -> PodcastEpisode {
        let trimmedSource = sourceMaterial.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSource.isEmpty else { throw PodcastStudioError.emptySource }

        await onStage?(.writingScript)
        let prompts = buildScriptPrompt(title: title, sourceMaterial: trimmedSource)
        let client = ProviderRegistry.client(for: provider.kind)
        var rawScript = ""
        for try await chunk in client.stream(
            prompt: prompts.user,
            options: ChatOptions(systemPrompt: prompts.system, temperature: 0.7),
            config: provider,
            apiKey: apiKey
        ) {
            if case .text(let delta) = chunk { rawScript += delta }
        }

        let script = try parseScriptJSON(rawScript, fallbackTitle: title)
        let total = script.lines.count
        await onStage?(.synthesizingAudio(completed: 0, total: total))

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-podcast-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 受控并发（最多 3 路并行）合成多音色音频片，避免打爆限流同时大幅提速。
        var indexedURLs: [Int: URL] = [:]
        let maxConcurrency = 3
        let lines = script.lines
        var nextIndex = 0
        var completed = 0

        try await withThrowingTaskGroup(of: (Int, URL).self) { group in
            func enqueueOne(_ i: Int) {
                let line = lines[i]
                let voice = (line.speaker == .hostA) ? voicePair.hostAVoice : voicePair.hostBVoice
                group.addTask {
                    let clipURL = try await SpeechService.synthesizeClipToFile(
                        text: line.text,
                        voice: voice,
                        engine: voicePair.engine,
                        ratePercent: voicePair.ratePercent,
                        outputDirectory: tempDir,
                        fileStem: String(format: "clip_%03d", i)
                    )
                    return (i, clipURL)
                }
            }

            while nextIndex < min(maxConcurrency, lines.count) {
                enqueueOne(nextIndex)
                nextIndex += 1
            }

            for try await (idx, url) in group {
                indexedURLs[idx] = url
                completed += 1
                await onStage?(.synthesizingAudio(completed: completed, total: total))
                if nextIndex < lines.count {
                    enqueueOne(nextIndex)
                    nextIndex += 1
                }
            }
        }

        let orderedClipURLs = (0..<lines.count).compactMap { indexedURLs[$0] }
        await onStage?(.composingM4A)

        let episodeID = UUID()
        let fileName = "podcast-\(episodeID.uuidString).m4a"
        let outDir = await MainActor.run { podcastDir }
        let outURL = outDir.appendingPathComponent(fileName)
        let pauses = lines.map(\.pauseAfterSeconds)
        let (durations, totalDur) = try await composeM4A(
            clipURLs: orderedClipURLs,
            pausesAfter: pauses,
            outputURL: outURL
        )
        let timeline = computeTimeline(lines: lines, clipDurations: durations)
        await onStage?(.finished)

        return PodcastEpisode(
            id: episodeID,
            title: script.title,
            summary: script.summary,
            audioFileName: fileName,
            duration: max(totalDur, timeline.totalDuration),
            chapters: timeline.chapters,
            timedLines: timeline.timedLines,
            createdAt: Date()
        )
    }
}

// MARK: - 播客播放与生成状态控制器（倍速 / 章节跳转 / 逐句同步高亮）

@MainActor
final class PodcastPlayerController: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let shared = PodcastPlayerController()

    static let playbackRates: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

    @Published private(set) var episodes: [PodcastEpisode] = []
    @Published private(set) var currentEpisode: PodcastEpisode?
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published var playbackRate: Float = 1.0 {
        didSet {
            player?.enableRate = true
            player?.rate = playbackRate
            updateNowPlayingInfo()
        }
    }
    @Published private(set) var activeLineIndex: Int?
    @Published private(set) var isGenerating = false
    @Published private(set) var generationStage: PodcastStudioService.GenerationStage?
    @Published var errorMessage: String?

    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var generateTask: Task<Void, Never>?
    #if os(iOS)
    private var remoteCommandsRegistered = false
    private var audioObserversInstalled = false
    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?
    private var wasPlayingBeforeInterruption = false
    #endif

    private var episodesIndexURL: URL {
        PodcastStudioService.podcastDir.appendingPathComponent("episodes.json")
    }

    private override init() {
        super.init()
        loadEpisodes()
    }

    func loadEpisodes() {
        guard let data = try? Data(contentsOf: episodesIndexURL),
              let list = try? JSONDecoder().decode([PodcastEpisode].self, from: data) else {
            episodes = []
            return
        }
        episodes = list
    }

    private func persistEpisodes() {
        guard let data = try? JSONEncoder().encode(episodes) else { return }
        try? data.write(to: episodesIndexURL, options: .atomic)
    }

    /// 从当前对话（Direct / Council / Compare / Debate 皆可）一键生成双人播客。
    func generate(from conversation: Conversation, using viewModel: AppViewModel) {
        let source = PodcastStudioService.extractSourceMaterial(from: conversation)
        startGeneration(title: conversation.title, sourceMaterial: source, using: viewModel)
    }

    /// 从任意知识库资料夹一键生成双人播客。
    func generate(from folder: KnowledgeFolder, using viewModel: AppViewModel) {
        let source = PodcastStudioService.extractSourceMaterial(from: folder)
        startGeneration(title: folder.name, sourceMaterial: source, using: viewModel)
    }

    private func startGeneration(title: String, sourceMaterial: String, using viewModel: AppViewModel) {
        guard !isGenerating else { return }
        let candidate = viewModel.providersForCurrentSend().panel.first(where: { !$0.kind.isCLI })
            ?? viewModel.providers.first(where: { $0.enabled && !$0.kind.isCLI })
        guard let provider = candidate else {
            errorMessage = PodcastStudioError.noLLMProvider.localizedDescription
            return
        }
        let key = provider.kind.needsAPIKey ? ((try? KeychainStore.load(id: provider.id)) ?? "") : ""
        let pair = PodcastVoicePair.defaultPair(for: TTSConfig.engine, ratePercent: TTSConfig.ratePercent)

        errorMessage = nil
        isGenerating = true
        generationStage = .writingScript
        generateTask?.cancel()
        generateTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.isGenerating = false
                self.generationStage = nil
            }
            do {
                let episode = try await PodcastStudioService.generateEpisode(
                    title: title,
                    sourceMaterial: sourceMaterial,
                    provider: provider,
                    apiKey: key,
                    voicePair: pair
                ) { stage in
                    self.generationStage = stage
                }
                self.episodes.insert(episode, at: 0)
                self.persistEpisodes()
                self.loadEpisode(episode, autoPlay: true)
            } catch {
                if !Task.isCancelled {
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func loadEpisode(_ episode: PodcastEpisode, autoPlay: Bool = false) {
        stopPlayback()
        currentEpisode = episode
        duration = episode.duration
        currentTime = 0
        activeLineIndex = episode.timedLines.isEmpty ? nil : 0

        let url = PodcastStudioService.audioURL(for: episode)
        do {
            #if os(iOS)
            activatePodcastAudioSession()
            registerRemoteCommandsIfNeeded()
            installAudioSessionObserversIfNeeded()
            #endif
            let p = try AVAudioPlayer(contentsOf: url)
            p.delegate = self
            p.enableRate = true
            p.rate = playbackRate
            p.prepareToPlay()
            player = p
            if p.duration > 0 { duration = p.duration }
            updateNowPlayingInfo()
            if autoPlay { play() }
        } catch {
            errorMessage = "无法加载播客音频：\(error.localizedDescription)"
        }
    }

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    func play() {
        guard let p = player else {
            if let ep = currentEpisode { loadEpisode(ep, autoPlay: true) }
            return
        }
        #if os(iOS)
        activatePodcastAudioSession()
        registerRemoteCommandsIfNeeded()
        installAudioSessionObserversIfNeeded()
        #endif
        p.enableRate = true
        p.rate = playbackRate
        p.play()
        isPlaying = true
        startTimer()
        updateNowPlayingInfo()
    }

    func pause() {
        player?.pause()
        isPlaying = false
        stopTimer()
        updateNowPlayingInfo()
    }

    func stopPlayback() {
        stopTimer()
        player?.stop()
        player = nil
        isPlaying = false
        updateNowPlayingInfo()
    }

    /// 关闭全局迷你播客条：停止播放、清空当前剧集并释放锁屏 Now Playing 卡片。
    func dismissPlayer() {
        stopPlayback()
        currentEpisode = nil
        currentTime = 0
        duration = 0
        activeLineIndex = nil
        updateNowPlayingInfo()
    }

    func seek(to time: TimeInterval) {
        let clamped = max(0, min(time, duration))
        player?.currentTime = clamped
        currentTime = clamped
        syncActiveLine()
        updateNowPlayingInfo()
    }

    func jumpToChapter(_ chapter: PodcastChapter) {
        seek(to: chapter.startTime)
        if !isPlaying { play() }
    }

    func jumpToLine(_ line: PodcastTimedLine) {
        seek(to: line.startTime)
        if !isPlaying { play() }
    }

    func cyclePlaybackRate() {
        let rates = Self.playbackRates
        if let idx = rates.firstIndex(of: playbackRate) {
            playbackRate = rates[(idx + 1) % rates.count]
        } else {
            playbackRate = 1.0
        }
    }

    func currentChapter() -> PodcastChapter? {
        guard let ep = currentEpisode,
              let idx = PodcastStudioService.activeChapterIndex(at: currentTime, in: ep.chapters),
              ep.chapters.indices.contains(idx) else { return nil }
        return ep.chapters[idx]
    }

    var activeChapterIndex: Int? {
        guard let ep = currentEpisode else { return nil }
        return PodcastStudioService.activeChapterIndex(at: currentTime, in: ep.chapters)
    }

    var activeLine: PodcastTimedLine? {
        guard let ep = currentEpisode,
              let idx = activeLineIndex,
              ep.timedLines.indices.contains(idx) else { return nil }
        return ep.timedLines[idx]
    }

    var activeLineProgress: Double {
        guard let line = activeLine else { return 0 }
        return PodcastStudioService.lineProgress(at: currentTime, line: line)
    }

    private func startTimer() {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let p = self.player, self.isPlaying else { return }
                self.currentTime = p.currentTime
                self.syncActiveLine()
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func syncActiveLine() {
        guard let lines = currentEpisode?.timedLines else {
            activeLineIndex = nil
            return
        }
        activeLineIndex = PodcastStudioService.activeLineIndex(at: currentTime, in: lines)
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isPlaying = false
            self.stopTimer()
            self.currentTime = self.duration
            self.updateNowPlayingInfo()
        }
    }

    // MARK: - iOS 锁屏 / 控制中心 Now Playing 与音频会话中断/拔耳机治理

    private func updateNowPlayingInfo() {
        #if os(iOS)
        let snapshot = PodcastAudioSessionPolicy.buildNowPlayingSnapshot(
            episode: currentEpisode,
            currentChapterTitle: currentChapter()?.title,
            duration: duration,
            currentTime: currentTime,
            playbackRate: playbackRate,
            isPlaying: isPlaying
        )
        guard let snapshot else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: snapshot.title,
            MPMediaItemPropertyArtist: snapshot.artist,
            MPMediaItemPropertyPlaybackDuration: snapshot.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: snapshot.elapsedTime,
            MPNowPlayingInfoPropertyPlaybackRate: snapshot.effectiveNowPlayingRate,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0
        ]
        #endif
    }

    #if os(iOS)
    private func activatePodcastAudioSession() {
        let session = AVAudioSession.sharedInstance()
        // 移除 .mixWithOthers，采用 .playback + .spokenAudio，才能向 iOS 声明锁屏与控制中心 Now Playing 所有权。
        try? session.setCategory(.playback, mode: .spokenAudio, options: [])
        try? session.setActive(true)
    }

    private func registerRemoteCommandsIfNeeded() {
        guard !remoteCommandsRegistered else { return }
        remoteCommandsRegistered = true
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.play() }
            return .success
        }

        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.pause() }
            return .success
        }

        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.togglePlayPause() }
            return .success
        }

        center.skipForwardCommand.isEnabled = true
        center.skipForwardCommand.preferredIntervals = [15]
        center.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.seek(to: self.currentTime + 15)
            }
            return .success
        }

        center.skipBackwardCommand.isEnabled = true
        center.skipBackwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.seek(to: self.currentTime - 15)
            }
            return .success
        }

        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let positionEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let target = positionEvent.positionTime
            Task { @MainActor [weak self] in
                self?.seek(to: target)
            }
            return .success
        }
    }

    private func installAudioSessionObserversIfNeeded() {
        guard !audioObserversInstalled else { return }
        audioObserversInstalled = true
        let session = AVAudioSession.sharedInstance()

        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: session,
            queue: .main
        ) { [weak self] note in
            let typeRaw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let optionsRaw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let type = typeRaw.flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            let shouldResume = AVAudioSession.InterruptionOptions(rawValue: optionsRaw).contains(.shouldResume)
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch type {
                case .began:
                    self.wasPlayingBeforeInterruption = self.isPlaying
                    if self.isPlaying {
                        self.pause()
                    }
                case .ended:
                    let resume = PodcastAudioSessionPolicy.shouldResumeAfterInterruption(
                        ended: true,
                        shouldResumeOption: shouldResume,
                        wasPlayingBeforeInterruption: self.wasPlayingBeforeInterruption
                    )
                    self.wasPlayingBeforeInterruption = false
                    if resume {
                        self.play()
                    }
                default:
                    break
                }
            }
        }

        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: session,
            queue: .main
        ) { [weak self] note in
            let reasonRaw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            let isOldUnavailable = reasonRaw.flatMap(AVAudioSession.RouteChangeReason.init(rawValue:)) == .oldDeviceUnavailable
            Task { @MainActor [weak self] in
                guard let self else { return }
                if PodcastAudioSessionPolicy.shouldPauseForOldDeviceUnavailable(
                    isOldDeviceUnavailable: isOldUnavailable,
                    isPlaying: self.isPlaying
                ) {
                    self.pause()
                }
            }
        }
    }
    #endif
}
