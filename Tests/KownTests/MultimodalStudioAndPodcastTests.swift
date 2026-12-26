import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import AVFoundation
@testable import Kown

/// 第 08 路多模态工坊单测套件：
/// 1. 多协议生图 / 图生图请求组装与 ImageIO 真实像素尺寸读取（OpenAI generations/edits + Gemini native）
/// 2. 生图模型池筛选与画廊盲测遮罩投票状态机
/// 3. Gemini Live / OpenAI Realtime 工具调用帧、画面帧、自适应采样率与置顶记忆注入
/// 4. 双人播客剧本 JSON 解析、时间轴/章节计算与 AVMutableComposition .m4a 真实拼接
/// 5. 多语种 Locale 归一化与 iPhone Duo 180° 面对面双屏同传状态机
final class MultimodalStudioAndPodcastTests: XCTestCase {

    // MARK: - Helpers

    /// 用 CoreGraphics + ImageIO 生成真实指定尺寸 PNG 字节（不依赖 AppKit / UIKit）。
    private func makeTestPNG(width: Int, height: Int) throws -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw XCTSkip("无法创建测试 CGContext")
        }
        ctx.setFillColor(red: 0.2, green: 0.5, blue: 0.85, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cgImage = try XCTUnwrap(ctx.makeImage())
        let out = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cgImage, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }

    /// 生成一段真实短暂正弦波音频 .caf 文件，用于测试 AVMutableComposition 拼接导出 .m4a。
    private func makeTestAudioClip(durationSeconds: Double, frequency: Double, at url: URL) throws {
        let sampleRate: Double = 24_000
        let frameCount = AVAudioFrameCount(sampleRate * durationSeconds)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
        buffer.frameLength = frameCount
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        for i in 0..<Int(frameCount) {
            samples[i] = Float(0.2 * sin(2.0 * .pi * frequency * Double(i) / sampleRate))
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
    }

    // MARK: - 1. 多协议生图 / 图生图请求组装与响应解析

    func testOpenAIGenerationRequestIncludesAspectRatioSizeAndAuth() throws {
        let req = try ImageGenerationClient.buildOpenAIGenerationRequest(
            baseURL: "https://api.openai.com/v1/",
            apiKey: "sk-test-123",
            model: "gpt-image-2",
            prompt: "赛博朋克雨夜东京",
            aspectRatio: .landscape16x9
        )
        XCTAssertEqual(req.url?.absoluteString, "https://api.openai.com/v1/images/generations")
        XCTAssertEqual(req.httpMethod, "POST")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer sk-test-123")
        let bodyData = try XCTUnwrap(req.httpBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
        XCTAssertEqual(json["model"] as? String, "gpt-image-2")
        XCTAssertEqual(json["size"] as? String, "1536x1024")
        XCTAssertEqual(json["prompt"] as? String, "赛博朋克雨夜东京")
        XCTAssertEqual(json["response_format"] as? String, "b64_json")
    }

    func testOpenAIEditsMultipartRequestEncodesReferenceImage() throws {
        let png = try makeTestPNG(width: 64, height: 48)
        let ref = ImageReferenceInput(data: png, mimeType: "image/png", fileName: "sketch.png")
        let req = try ImageGenerationClient.buildOpenAIEditsRequest(
            baseURL: "https://api.openai.com/v1",
            apiKey: "sk-edit",
            model: "gpt-image-2",
            prompt: "改为水彩日落风格",
            referenceImage: ref,
            aspectRatio: .portrait9x16,
            boundary: "TEST-BOUNDARY"
        )
        XCTAssertEqual(req.url?.absoluteString, "https://api.openai.com/v1/images/edits")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Content-Type"), "multipart/form-data; boundary=TEST-BOUNDARY")
        let body = try XCTUnwrap(req.httpBody)
        let latin = String(data: body, encoding: .isoLatin1) ?? ""
        XCTAssertTrue(latin.contains("name=\"model\"\r\n\r\ngpt-image-2"))
        XCTAssertTrue(latin.contains("name=\"size\"\r\n\r\n1024x1536"))
        XCTAssertTrue(latin.contains("name=\"image\"; filename=\"sketch.png\""))
        XCTAssertTrue(latin.contains("Content-Type: image/png"))
        XCTAssertTrue(latin.contains("--TEST-BOUNDARY--"))
    }

    func testGeminiNativeImageGenerateAndEditRequestAssembly() throws {
        let png = try makeTestPNG(width: 80, height: 60)
        let ref = ImageReferenceInput(data: png, mimeType: "image/png", fileName: "orig.png")
        let req = try ImageGenerationClient.buildGeminiGenerateRequest(
            baseURL: "https://generativelanguage.googleapis.com/v1beta",
            apiKey: "AIzaTestKey",
            model: "gemini-2.5-flash-image",
            prompt: "添加电影感暖光",
            referenceImage: ref,
            aspectRatio: .standard4x3
        )
        let urlStr = try XCTUnwrap(req.url?.absoluteString)
        XCTAssertTrue(urlStr.contains("/models/gemini-2.5-flash-image:generateContent"))
        XCTAssertTrue(urlStr.contains("key=AIzaTestKey"))

        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(req.httpBody)) as? [String: Any])
        let genCfg = try XCTUnwrap(json["generationConfig"] as? [String: Any])
        XCTAssertEqual(genCfg["responseModalities"] as? [String], ["TEXT", "IMAGE"])
        let imgCfg = try XCTUnwrap(genCfg["imageConfig"] as? [String: Any])
        XCTAssertEqual(imgCfg["aspectRatio"] as? String, "4:3")

        let contents = try XCTUnwrap(json["contents"] as? [[String: Any]])
        let parts = try XCTUnwrap(contents.first?["parts"] as? [[String: Any]])
        XCTAssertEqual(parts.count, 2)
        XCTAssertNotNil(parts[0]["inlineData"])
        XCTAssertEqual(parts[1]["text"] as? String, "添加电影感暖光")
    }

    func testImageIOReadsRealPixelDimensionsFromOpenAIAndGeminiResponses() throws {
        let png = try makeTestPNG(width: 120, height: 80)
        let meta = ImageGenerationClient.inspectImageMetadata(png)
        XCTAssertEqual(meta.width, 120)
        XCTAssertEqual(meta.height, 80)
        XCTAssertEqual(meta.mimeType, "image/png")

        let openAIJSON: [String: Any] = [
            "data": [
                ["b64_json": png.base64EncodedString(), "revised_prompt": "expanded prompt"]
            ]
        ]
        let openAIOutputs = try ImageGenerationClient.parseOpenAIResponseData(
            try JSONSerialization.data(withJSONObject: openAIJSON)
        )
        XCTAssertEqual(openAIOutputs.count, 1)
        XCTAssertEqual(openAIOutputs[0].pixelWidth, 120)
        XCTAssertEqual(openAIOutputs[0].pixelHeight, 80)
        XCTAssertEqual(openAIOutputs[0].revisedPrompt, "expanded prompt")

        let geminiJSON: [String: Any] = [
            "candidates": [
                [
                    "content": [
                        "parts": [
                            ["text": "已按 4:3 生成"],
                            ["inlineData": ["mimeType": "image/png", "data": png.base64EncodedString()]]
                        ]
                    ]
                ]
            ]
        ]
        let geminiOutputs = try ImageGenerationClient.parseGeminiResponseData(
            try JSONSerialization.data(withJSONObject: geminiJSON)
        )
        XCTAssertEqual(geminiOutputs.count, 1)
        XCTAssertEqual(geminiOutputs[0].pixelWidth, 120)
        XCTAssertEqual(geminiOutputs[0].pixelHeight, 80)
        XCTAssertEqual(geminiOutputs[0].captionText, "已按 4:3 生成")
    }

    // MARK: - 2. 生图模型池筛选与盲测投票状态机

    func testImageArenaModelFilterExcludesTextOnlyAndUnsupportedProviders() {
        let providers = [
            ProviderConfig(displayName: "OpenAI Image", kind: .openAICompatible, model: "gpt-image-2", enabled: true),
            ProviderConfig(displayName: "OpenAI Chat", kind: .openAICompatible, model: "gpt-4o", enabled: true),
            ProviderConfig(displayName: "Gemini Image", kind: .gemini, model: "gemini-2.5-flash-image", enabled: true),
            ProviderConfig(displayName: "Gemini Text", kind: .gemini, model: "gemini-2.5-pro", enabled: true),
            ProviderConfig(displayName: "SiliconFlow Flux", kind: .openAICompatible, model: "black-forest-labs/FLUX.1-schnell", enabled: true),
            ProviderConfig(displayName: "Anthropic", kind: .anthropic, model: "claude-sonnet-4-6", enabled: true),
            ProviderConfig(displayName: "CLI", kind: .cliCommand, enabled: true),
            ProviderConfig(displayName: "Disabled Image", kind: .openAICompatible, model: "gpt-image-2", enabled: false)
        ]

        let defaults = ImageArenaModelFilter.defaultImageProviders(from: providers)
        XCTAssertEqual(Set(defaults.map(\.displayName)), ["OpenAI Image", "Gemini Image", "SiliconFlow Flux"])

        let eligible = ImageArenaModelFilter.eligibleProviders(from: providers)
        XCTAssertEqual(eligible.count, 5, "协议兼容且已启用的 OpenAI/Gemini 共 5 个（排除 Anthropic/CLI/未启用）")
    }

    func testBlindVotingSessionMasksRevealsAndPreventsDuplicateVotes() {
        var session = ImageArenaBlindSession(providerIDs: ["p1", "p2", "p3"], shuffle: false)
        XCTAssertFalse(session.isRevealed)
        XCTAssertNil(session.winnerProviderID)
        XCTAssertEqual(session.slots.map(\.anonymousTitle), ["画作 A", "画作 B", "画作 C"])

        let outcome = session.vote(slotIndex: 1)
        XCTAssertEqual(outcome?.winnerProviderID, "p2")
        XCTAssertEqual(outcome?.loserProviderIDs, ["p1", "p3"])
        XCTAssertTrue(session.isRevealed)
        XCTAssertEqual(session.winnerProviderID, "p2")

        // 幂等：重复投票返回 nil
        XCTAssertNil(session.vote(slotIndex: 0))

        // 重置盲测遮罩后可再次进入盲测状态
        session.resetBlindMask(reshuffle: false)
        XCTAssertFalse(session.isRevealed)
        XCTAssertNil(session.winnerProviderID)
        session.revealWithoutVoting()
        XCTAssertTrue(session.isRevealed)
        XCTAssertNil(session.winnerProviderID)
    }

    // MARK: - 3. Gemini Live & OpenAI Realtime 工具调用 / 画面帧 / 采样率 / 置顶记忆

    func testGeminiLiveToolCallAndToolResponseRoundTrip() throws {
        let toolDecls = try XCTUnwrap(RealtimeLiveParser.encodeToolDeclarations([ToolCatalog.webSearch]))
        XCTAssertEqual(toolDecls.first?.functionDeclarations.first?.name, "web_search")

        // 下行 toolCall 帧解码（不再被 LiveIgnoredObject 丢弃）
        let serverFrame = """
        {"toolCall":{"functionCalls":[{"id":"fn-1","name":"web_search","args":{"query":"Swift 6 concurrency","limit":5}}]}}
        """
        let (events, raw) = RealtimeLiveParser.decodeServerEvents(Data(serverFrame.utf8))
        XCTAssertNil(raw)
        guard case .toolCall(let calls)? = events.first else {
            return XCTFail("Gemini toolCall 帧应产出 .toolCall 事件，实际：\(events)")
        }
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls[0].id, "fn-1")
        XCTAssertEqual(calls[0].name, "web_search")
        XCTAssertTrue(calls[0].argumentsJSON.contains("Swift 6 concurrency"))

        // 上行 toolResponse 帧编码
        let toolResult = ToolResult(
            callID: "fn-1",
            name: "web_search",
            content: #"{"results":[{"title":"Swift.org"}]}"#,
            summary: "✓ 找到 1 条结果",
            isError: false
        )
        let respEnv = RealtimeLiveParser.makeToolResponseEnvelope([toolResult])
        let encoded = try JSONEncoder().encode(respEnv)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let toolResp = try XCTUnwrap(json["toolResponse"] as? [String: Any])
        let fnResps = try XCTUnwrap(toolResp["functionResponses"] as? [[String: Any]])
        XCTAssertEqual(fnResps.first?["id"] as? String, "fn-1")
        XCTAssertEqual(fnResps.first?["name"] as? String, "web_search")

        // 上行视频画面帧编码
        let videoEnv = LiveClientEnvelope(realtimeInput: LiveRealtimeInput(
            video: LiveBlob(mimeType: "image/jpeg", data: Data([0xFF, 0xD8]).base64EncodedString())
        ))
        let videoJSON = try XCTUnwrap(
            JSONSerialization.jsonObject(with: try JSONEncoder().encode(videoEnv)) as? [String: Any]
        )
        let ri = try XCTUnwrap(videoJSON["realtimeInput"] as? [String: Any])
        let video = try XCTUnwrap(ri["video"] as? [String: Any])
        XCTAssertEqual(video["mimeType"] as? String, "image/jpeg")
    }

    func testOpenAIRealtimeProtocolEncodingAndDecoding() throws {
        let req = try XCTUnwrap(OpenAIRealtimeProtocol.makeWebSocketRequest(
            apiKey: "sk-rt",
            model: "gpt-4o-realtime-preview",
            customBase: "https://relay.openai.example/v1"
        ))
        XCTAssertEqual(req.url?.absoluteString, "wss://relay.openai.example/v1/realtime?model=gpt-4o-realtime-preview")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer sk-rt")
        XCTAssertEqual(req.value(forHTTPHeaderField: "OpenAI-Beta"), "realtime=v1")

        let updateStr = try OpenAIRealtimeProtocol.encodeSessionUpdate(
            instructions: "保持简明",
            voice: "coral",
            tools: [ToolCatalog.createReminder]
        )
        let updateObj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(updateStr.utf8)) as? [String: Any])
        XCTAssertEqual(updateObj["type"] as? String, "session.update")
        let session = try XCTUnwrap(updateObj["session"] as? [String: Any])
        XCTAssertEqual(session["voice"] as? String, "coral")
        XCTAssertEqual(session["input_audio_format"] as? String, "pcm16")
        let tools = try XCTUnwrap(session["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.first?["name"] as? String, "create_reminder")

        // 解码 session.updated / barge-in / audio / toolCall / error
        XCTAssertEqual(
            OpenAIRealtimeProtocol.decodeServerEvents(Data(#"{"type":"session.updated"}"#.utf8)).events,
            [.setupComplete]
        )
        XCTAssertEqual(
            OpenAIRealtimeProtocol.decodeServerEvents(Data(#"{"type":"input_audio_buffer.speech_started"}"#.utf8)).events,
            [.interrupted]
        )

        let fnDone = #"{"type":"response.function_call_arguments.done","call_id":"call_42","name":"create_reminder","arguments":"{\"title\":\"交周报\"}"}"#
        let (fnEvents, fnRaw) = OpenAIRealtimeProtocol.decodeServerEvents(Data(fnDone.utf8))
        XCTAssertNil(fnRaw)
        XCTAssertEqual(fnEvents, [.toolCall([
            RealtimeToolCallRequest(id: "call_42", name: "create_reminder", argumentsJSON: #"{"title":"交周报"}"#)
        ])])

        let trJSON = try OpenAIRealtimeProtocol.encodeToolResponse(ToolResult(
            callID: "call_42", name: "create_reminder", content: #"{"success":true}"#, summary: "ok", isError: false
        ))
        XCTAssertTrue(trJSON.contains("function_call_output"))
        XCTAssertTrue(trJSON.contains("call_42"))

        let errFrame = #"{"type":"error","error":{"code":"invalid_api_key","message":"bad key"}}"#
        let (errEvents, _) = OpenAIRealtimeProtocol.decodeServerEvents(Data(errFrame.utf8))
        guard case .serverError(let msg)? = errEvents.first else {
            return XCTFail("OpenAI error 帧必须产出 serverError")
        }
        XCTAssertTrue(msg.contains("bad key"))
    }

    func testRealtimePipelineAdaptiveSampleRatesThrottleScalingAndPinnedMemory() throws {
        let geminiPipeline = RealtimeAudioPipeline(inputSampleRate: 16_000, outputSampleRate: 24_000)
        XCTAssertEqual(geminiPipeline.chunkBytes, 4800)

        let openAIPipeline = RealtimeAudioPipeline(inputSampleRate: 24_000, outputSampleRate: 24_000)
        XCTAssertEqual(openAIPipeline.chunkBytes, 7200)

        // ~1fps 节流校验
        var throttle = RealtimeFrameThrottle(minInterval: 1.0)
        let t0 = Date(timeIntervalSince1970: 1000)
        XCTAssertTrue(throttle.shouldAccept(now: t0))
        XCTAssertFalse(throttle.shouldAccept(now: t0.addingTimeInterval(0.4)))
        XCTAssertTrue(throttle.shouldAccept(now: t0.addingTimeInterval(1.05)))

        // 缩放至最长边 ≤ 768px JPEG
        let bigPNG = try makeTestPNG(width: 1536, height: 1024)
        let scaledJPEG = try XCTUnwrap(RealtimeVideoCapturer.encodeScaledJPEG(from: bigPNG, maxDimension: 768, quality: 0.7))
        let meta = ImageGenerationClient.inspectImageMetadata(scaledJPEG)
        XCTAssertEqual(meta.mimeType, "image/jpeg")
        XCTAssertLessThanOrEqual(max(meta.width, meta.height), 768)

        // 置顶个人记忆注入
        let items = [
            MemoryItem(text: "偏好用简洁要点回答", pinned: true),
            MemoryItem(text: "普通未置顶记忆", pinned: false),
            MemoryItem(text: "正在开发 SwiftUI 折叠屏应用", pinned: true)
        ]
        let injected = RealtimeVoiceController.pinnedMemoryBlock(from: items)
        XCTAssertEqual(injected.count, 2)
        XCTAssertTrue(injected.block?.contains("偏好用简洁要点回答") == true)
        XCTAssertTrue(injected.block?.contains("正在开发 SwiftUI 折叠屏应用") == true)
        XCTAssertFalse(injected.block?.contains("普通未置顶记忆") == true)
    }

    // MARK: - 4. 双人播客剧本 JSON 解析、时间轴计算与 AVMutableComposition .m4a 拼接

    func testPodcastScriptJSONParsingAndTimelineComputation() throws {
        let raw = """
        好的，这是为你生成的播客剧本：
        ```json
        {
          "title": "Swift 6 并发实战",
          "summary": "两位主播拆解严格并发检查与 Actor 最佳实践。",
          "hostAName": "林哲",
          "hostBName": "苏瑶",
          "lines": [
            {
              "speaker": "hostA",
              "chapterTitle": "开场与痛点",
              "text": "欢迎收听本期技术简报，今天聊聊 Swift 6 的严格并发。",
              "pauseAfterSeconds": 0.4
            },
            {
              "speaker": "B",
              "text": "很多人一打开 StrictConcurrency 就满屏报错，其实核心就两条！",
              "pauseAfterSeconds": 0.3
            },
            {
              "speaker": "hostA",
              "chapterTitle": "核心策略",
              "text": "第一条是区分 MainActor UI 层与后台纯函数。",
              "pauseAfterSeconds": 0.5
            }
          ]
        }
        ```
        """

        let script = try PodcastStudioService.parseScriptJSON(raw)
        XCTAssertEqual(script.title, "Swift 6 并发实战")
        XCTAssertEqual(script.lines.count, 3)
        XCTAssertEqual(script.lines[0].speaker, .hostA)
        XCTAssertEqual(script.lines[1].speaker, .hostB)
        XCTAssertEqual(script.lines[1].speakerName, "苏瑶")

        let timeline = PodcastStudioService.computeTimeline(
            lines: script.lines,
            clipDurations: [3.0, 2.5, 4.0]
        )
        // Line 0: [0.0, 3.0], pause 0.4 -> Line 1: [3.4, 5.9], pause 0.3 -> Line 2: [6.2, 10.2]
        XCTAssertEqual(timeline.timedLines.count, 3)
        XCTAssertEqual(timeline.timedLines[0].startTime, 0.0, accuracy: 0.001)
        XCTAssertEqual(timeline.timedLines[0].endTime, 3.0, accuracy: 0.001)
        XCTAssertEqual(timeline.timedLines[1].startTime, 3.4, accuracy: 0.001)
        XCTAssertEqual(timeline.timedLines[1].endTime, 5.9, accuracy: 0.001)
        XCTAssertEqual(timeline.timedLines[2].startTime, 6.2, accuracy: 0.001)
        XCTAssertEqual(timeline.timedLines[2].endTime, 10.2, accuracy: 0.001)
        XCTAssertEqual(timeline.totalDuration, 10.2, accuracy: 0.001)

        XCTAssertEqual(timeline.chapters.count, 2)
        XCTAssertEqual(timeline.chapters[0].title, "开场与痛点")
        XCTAssertEqual(timeline.chapters[0].endTime, 6.2, accuracy: 0.001)
        XCTAssertEqual(timeline.chapters[1].title, "核心策略")
        XCTAssertEqual(timeline.chapters[1].startTime, 6.2, accuracy: 0.001)
        XCTAssertEqual(timeline.chapters[1].endTime, 10.2, accuracy: 0.001)

        XCTAssertEqual(PodcastStudioService.activeLineIndex(at: 1.5, in: timeline.timedLines), 0)
        XCTAssertEqual(PodcastStudioService.activeLineIndex(at: 3.2, in: timeline.timedLines), 0)
        XCTAssertEqual(PodcastStudioService.activeLineIndex(at: 4.5, in: timeline.timedLines), 1)
        XCTAssertEqual(PodcastStudioService.activeLineIndex(at: 8.0, in: timeline.timedLines), 2)
    }

    func testPodcastSourceMaterialExtractsDebateAndKnowledgeFolder() {
        let folder = KnowledgeFolder(
            name: "架构备忘",
            docs: [KnowledgeDoc(name: "rag.md", text: "本地 BM25 与向量检索结合")]
        )
        let folderText = PodcastStudioService.extractSourceMaterial(from: folder)
        XCTAssertTrue(folderText.contains("架构备忘"))
        XCTAssertTrue(folderText.contains("本地 BM25"))

        let pA = ProviderConfig(displayName: "模型甲", kind: .openAICompatible, model: "gpt-4o", enabled: true)
        let pid = pA.id.uuidString
        let turn = Turn(
            prompt: "Monorepo 还是 Polyrepo？",
            systemPrompt: "",
            providerSnapshot: [pid: pA],
            panelOrder: [pid],
            debateRounds: [
                DebateRound(index: 1, title: "首轮立论", responses: [pid: "Monorepo 更利于原子重构"], panelOrder: [pid])
            ]
        )
        let conv = Conversation(title: "代码仓库辩论", mode: .debate, turns: [turn])
        let convText = PodcastStudioService.extractSourceMaterial(from: conv)
        XCTAssertTrue(convText.contains("首轮立论"))
        XCTAssertTrue(convText.contains("Monorepo 更利于原子重构"))
    }

    func testPodcastComposeM4ASplicesAudioClipsWithSilenceGaps() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-podcast-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let clip1 = dir.appendingPathComponent("clip1.caf")
        let clip2 = dir.appendingPathComponent("clip2.caf")
        let outM4A = dir.appendingPathComponent("episode.m4a")

        try makeTestAudioClip(durationSeconds: 0.35, frequency: 440, at: clip1)
        try makeTestAudioClip(durationSeconds: 0.40, frequency: 660, at: clip2)

        let result = try await PodcastStudioService.composeM4A(
            clipURLs: [clip1, clip2],
            pausesAfter: [0.30, 0.0],
            outputURL: outM4A
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: outM4A.path))
        let attrs = try FileManager.default.attributesOfItem(atPath: outM4A.path)
        let fileSize = (attrs[.size] as? Int) ?? 0
        XCTAssertGreaterThan(fileSize, 0)
        XCTAssertEqual(result.durations.count, 2)
        XCTAssertGreaterThan(result.totalDuration, 0.95, "两段音频 (0.35 + 0.40) + 0.30s 气口静音应约 1.05s")
    }

    // MARK: - 5. 多语种同传与 iPhone Duo 180° 双屏状态切换

    func testSpeechRecognizerLocaleNormalization() {
        XCTAssertEqual(SpeechRecognizer.normalizedLocaleIdentifier("zh_cn"), "zh-CN")
        XCTAssertEqual(SpeechRecognizer.normalizedLocaleIdentifier(" en-us "), "en-US")
        XCTAssertEqual(SpeechRecognizer.normalizedLocaleIdentifier(""), "zh-CN")
    }

    func testDuoInterpreterSessionStateSwitchesLocalesAndRotation() {
        XCTAssertEqual(DuoInterpreterSessionState.centralCreaseHeight, 24)

        var state = DuoInterpreterSessionState(selfLanguage: .zhCN, partnerLanguage: .jaJP)
        XCTAssertEqual(state.partnerRotationDegrees, 180)
        XCTAssertNil(state.activeSpeaker)

        // 我方说话 -> 中文 Locale，目标译文日语
        let selfLocale = state.beginListening(side: .selfSide)
        XCTAssertEqual(selfLocale.identifier, "zh-CN")
        XCTAssertEqual(state.activeSpeaker, .selfSide)
        XCTAssertEqual(state.targetLanguage(for: .selfSide), .jaJP)

        // 对方说话 -> 日语 Locale，目标译文中文
        let partnerLocale = state.beginListening(side: .partnerSide)
        XCTAssertEqual(partnerLocale.identifier, "ja-JP")
        XCTAssertEqual(state.activeSpeaker, .partnerSide)
        XCTAssertEqual(state.targetLanguage(for: .partnerSide), .zhCN)

        // 停止并互换语种
        state.stopListening()
        XCTAssertNil(state.activeSpeaker)
        state.swapLanguages()
        XCTAssertEqual(state.selfLanguage, .jaJP)
        XCTAssertEqual(state.partnerLanguage, .zhCN)

        // 关闭面对面旋转 -> 0°
        state.faceToFaceRotated = false
        XCTAssertEqual(state.partnerRotationDegrees, 0)
    }
}
