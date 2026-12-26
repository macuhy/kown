import Foundation
import ImageIO

/// 生图画幅比例选项。跨 OpenAI `/images/*` 与 Gemini 原生 `generateContent` 统一抽象。
enum ImageAspectRatio: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case square = "1:1"
    case landscape16x9 = "16:9"
    case portrait9x16 = "9:16"
    case standard4x3 = "4:3"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .square:        return "1:1 方形"
        case .landscape16x9: return "16:9 横屏"
        case .portrait9x16:  return "9:16 竖屏"
        case .standard4x3:   return "4:3 标准"
        }
    }

    /// OpenAI `/images/generations` 与 `/images/edits` 的 `size` 参数映射。
    var openAISize: String {
        switch self {
        case .square:        return "1024x1024"
        case .landscape16x9: return "1536x1024"
        case .portrait9x16:  return "1024x1536"
        case .standard4x3:   return "1024x768"
        }
    }

    /// Gemini `generationConfig.imageConfig.aspectRatio` 参数。
    var geminiAspectRatio: String { rawValue }
}

/// 生图底层协议分发类型。
enum ImageGenerationProtocol: String, Codable, Equatable, Sendable {
    case openAIGenerations
    case openAIEdits
    case geminiNative
}

/// 图生图 / 以图微调的参考图输入。
struct ImageReferenceInput: Equatable, Hashable, Sendable {
    let data: Data
    let mimeType: String
    let fileName: String

    init(data: Data, mimeType: String = "image/png", fileName: String = "reference.png") {
        self.data = data
        self.mimeType = mimeType
        self.fileName = fileName
    }
}

/// 一次生图返回的单张结果（附带用 ImageIO 读取的真实像素尺寸与 MIME）。
struct GeneratedImageOutput: Equatable, Sendable {
    let data: Data
    let mimeType: String
    let pixelWidth: Int
    let pixelHeight: Int
    let revisedPrompt: String?
    let captionText: String?

    init(data: Data,
         mimeType: String,
         pixelWidth: Int,
         pixelHeight: Int,
         revisedPrompt: String? = nil,
         captionText: String? = nil) {
        self.data = data
        self.mimeType = mimeType
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.revisedPrompt = revisedPrompt
        self.captionText = captionText
    }
}

/// 生图模型池筛选器：剔除不支持生图的纯文本模型与协议不兼容厂商，同时允许用户显式勾选覆盖。
enum ImageArenaModelFilter {
    private static let openAIImageKeywords = [
        "gpt-image", "dall-e", "dalle", "flux", "sdxl", "sd3", "stable-diffusion",
        "kolors", "cogview", "wanx", "seedream", "recraft", "ideogram",
        "playground", "imagen", "janus", "qwen-image", "hunyuan-image", "image"
    ]

    /// 协议层面是否支持生图（仅 OpenAI 兼容 与 Google Gemini；排除 CLI / Anthropic / AppleFM）。
    static func isProtocolSupported(_ config: ProviderConfig) -> Bool {
        config.enabled && (config.kind == .openAICompatible || config.kind == .gemini)
    }

    /// 启发式判断当前配置的 model 是否具备原生生图能力，用于自动过滤纯文本模型。
    static func isLikelyImageCapable(_ config: ProviderConfig) -> Bool {
        guard isProtocolSupported(config) else { return false }
        let model = config.model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !model.isEmpty else { return false }
        switch config.kind {
        case .gemini:
            return model.contains("image") || model.contains("imagen")
        case .openAICompatible:
            return openAIImageKeywords.contains { model.contains($0) }
        case .anthropic, .cliCommand, .appleFM:
            return false
        }
    }

    /// 从所有 provider 里筛出可勾选的协议兼容列表。
    static func eligibleProviders(from providers: [ProviderConfig]) -> [ProviderConfig] {
        providers.filter(isProtocolSupported)
    }

    /// 默认勾选的生图阵容：优先只选识别为生图模型的 provider；若用户均未配专用生图模型，则返回空集合提示挑选。
    static func defaultImageProviders(from providers: [ProviderConfig]) -> [ProviderConfig] {
        providers.filter(isLikelyImageCapable)
    }
}

/// 多厂商图像生成与图生图客户端：
/// - OpenAI 兼容 `/images/generations`（文生图）
/// - OpenAI 兼容 `/images/edits`（图生图 / multipart 微调）
/// - Google Gemini 原生多模态 `generateContent`（`responseModalities: ["TEXT", "IMAGE"]`）
/// 并通过 `ImageIO` 读取真实返回像素尺寸与 MIME。
enum ImageGenerationClient {
    /// 保持既有接口 100% 向后兼容：OpenAI `/images/generations` 返回原始图片字节数组。
    static func generate(baseURL: String, apiKey: String, model: String,
                         prompt: String, size: String = "1024x1024") async throws -> [Data] {
        let req = try buildOpenAIGenerationRequest(
            baseURL: baseURL,
            apiKey: apiKey,
            model: model,
            prompt: prompt,
            aspectRatio: .square,
            sizeOverride: size
        )
        let outputs = try await performOpenAIRequest(req)
        return outputs.map(\.data)
    }

    /// 统一多厂商生图 / 图生图入口。按 `provider.kind` 与 `referenceImage` 自动路由协议。
    static func generateImages(provider: ProviderConfig,
                               apiKey: String,
                               prompt: String,
                               aspectRatio: ImageAspectRatio = .square,
                               referenceImage: ImageReferenceInput? = nil) async throws -> [GeneratedImageOutput] {
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPrompt.isEmpty else {
            throw NSError(domain: "ImageGen", code: -10,
                          userInfo: [NSLocalizedDescriptionKey: "生图提示词不能为空"])
        }
        switch resolvedProtocol(for: provider.kind, hasReferenceImage: referenceImage != nil) {
        case .openAIGenerations:
            let req = try buildOpenAIGenerationRequest(
                baseURL: provider.baseURL,
                apiKey: apiKey,
                model: provider.model,
                prompt: trimmedPrompt,
                aspectRatio: aspectRatio
            )
            return try await performOpenAIRequest(req)

        case .openAIEdits:
            guard let ref = referenceImage else {
                throw NSError(domain: "ImageGen", code: -11,
                              userInfo: [NSLocalizedDescriptionKey: "图生图缺少参考图片"])
            }
            let req = try buildOpenAIEditsRequest(
                baseURL: provider.baseURL,
                apiKey: apiKey,
                model: provider.model,
                prompt: trimmedPrompt,
                referenceImage: ref,
                aspectRatio: aspectRatio
            )
            return try await performOpenAIRequest(req)

        case .geminiNative:
            let req = try buildGeminiGenerateRequest(
                baseURL: provider.baseURL,
                apiKey: apiKey,
                model: provider.model,
                prompt: trimmedPrompt,
                referenceImage: referenceImage,
                aspectRatio: aspectRatio
            )
            return try await performGeminiRequest(req)

        case nil:
            throw NSError(domain: "ImageGen", code: -12,
                          userInfo: [NSLocalizedDescriptionKey: "当前厂商（\(provider.kind.displayName)）不支持图像生成"])
        }
    }

    /// 根据 provider 类型和是否带参考图决定底层协议。
    static func resolvedProtocol(for kind: ProviderKind, hasReferenceImage: Bool) -> ImageGenerationProtocol? {
        switch kind {
        case .openAICompatible:
            return hasReferenceImage ? .openAIEdits : .openAIGenerations
        case .gemini:
            return .geminiNative
        case .anthropic, .cliCommand, .appleFM:
            return nil
        }
    }

    // MARK: - 纯函数请求组装（可单测）

    /// OpenAI `/images/generations` JSON 请求。
    static func buildOpenAIGenerationRequest(baseURL: String,
                                             apiKey: String,
                                             model: String,
                                             prompt: String,
                                             aspectRatio: ImageAspectRatio = .square,
                                             sizeOverride: String? = nil) throws -> URLRequest {
        let base = normalizedBaseURL(baseURL)
        guard let url = URL(string: base + "/images/generations") else {
            throw NSError(domain: "ImageGen", code: -1, userInfo: [NSLocalizedDescriptionKey: "图像生成 URL 无效"])
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        req.timeoutInterval = 120
        let body: [String: Any] = [
            "model": model,
            "prompt": prompt,
            "n": 1,
            "size": sizeOverride ?? aspectRatio.openAISize,
            "response_format": "b64_json"
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    /// OpenAI `/images/edits` multipart/form-data 图生图请求。
    static func buildOpenAIEditsRequest(baseURL: String,
                                        apiKey: String,
                                        model: String,
                                        prompt: String,
                                        referenceImage: ImageReferenceInput,
                                        aspectRatio: ImageAspectRatio = .square,
                                        boundary: String = "KownImageEdit-\(UUID().uuidString)") throws -> URLRequest {
        let base = normalizedBaseURL(baseURL)
        guard let url = URL(string: base + "/images/edits") else {
            throw NSError(domain: "ImageGen", code: -1, userInfo: [NSLocalizedDescriptionKey: "图生图 URL 无效"])
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        req.timeoutInterval = 120

        var body = Data()
        func appendField(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
            body.append(Data("\(value)\r\n".utf8))
        }

        appendField("model", model)
        appendField("prompt", prompt)
        appendField("n", "1")
        appendField("size", aspectRatio.openAISize)
        appendField("response_format", "b64_json")

        let safeFileName = referenceImage.fileName.isEmpty ? "reference.png" : referenceImage.fileName
        let safeMime = referenceImage.mimeType.isEmpty ? "image/png" : referenceImage.mimeType
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"image\"; filename=\"\(safeFileName)\"\r\n".utf8))
        body.append(Data("Content-Type: \(safeMime)\r\n\r\n".utf8))
        body.append(referenceImage.data)
        body.append(Data("\r\n".utf8))
        body.append(Data("--\(boundary)--\r\n".utf8))

        req.httpBody = body
        return req
    }

    /// Google Gemini 原生多模态生图 / 改图请求（`generateContent` + `responseModalities: ["TEXT", "IMAGE"]`）。
    static func buildGeminiGenerateRequest(baseURL: String,
                                           apiKey: String,
                                           model: String,
                                           prompt: String,
                                           referenceImage: ImageReferenceInput? = nil,
                                           aspectRatio: ImageAspectRatio = .square) throws -> URLRequest {
        let base = normalizedBaseURL(baseURL.isEmpty ? ProviderKind.gemini.defaultBaseURL : baseURL)
        let modelPath = model.hasPrefix("models/") ? "/\(model):generateContent" : "/models/\(model):generateContent"
        guard var comps = URLComponents(string: base + modelPath) else {
            throw NSError(domain: "ImageGen", code: -1, userInfo: [NSLocalizedDescriptionKey: "Gemini 生图 URL 无效"])
        }
        var items = comps.queryItems ?? []
        if !apiKey.isEmpty {
            items.append(URLQueryItem(name: "key", value: apiKey))
        }
        comps.queryItems = items.isEmpty ? nil : items
        guard let url = comps.url else {
            throw NSError(domain: "ImageGen", code: -1, userInfo: [NSLocalizedDescriptionKey: "Gemini 生图 URL 构造失败"])
        }

        var parts: [[String: Any]] = []
        if let ref = referenceImage {
            parts.append([
                "inlineData": [
                    "mimeType": ref.mimeType.isEmpty ? "image/png" : ref.mimeType,
                    "data": ref.data.base64EncodedString()
                ]
            ])
        }
        parts.append(["text": prompt])

        let body: [String: Any] = [
            "contents": [
                [
                    "role": "user",
                    "parts": parts
                ]
            ],
            "generationConfig": [
                "responseModalities": ["TEXT", "IMAGE"],
                "imageConfig": [
                    "aspectRatio": aspectRatio.geminiAspectRatio
                ]
            ]
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 120
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    // MARK: - 真实图片元数据读取（ImageIO）

    /// 使用 ImageIO 读取图片真实像素宽高与 MIME 类型；解码失败时安全回退。
    static func inspectImageMetadata(_ data: Data, fallbackMime: String = "image/png")
        -> (width: Int, height: Int, mimeType: String) {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else {
            return (1024, 1024, fallbackMime)
        }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let width = (props?[kCGImagePropertyPixelWidth] as? Int).flatMap { $0 > 0 ? $0 : nil } ?? 1024
        let height = (props?[kCGImagePropertyPixelHeight] as? Int).flatMap { $0 > 0 ? $0 : nil } ?? 1024

        let mime: String
        if let uti = CGImageSourceGetType(src) as String? {
            switch uti {
            case "public.png":           mime = "image/png"
            case "public.jpeg":          mime = "image/jpeg"
            case "org.webmproject.webp": mime = "image/webp"
            case "com.compuserve.gif":   mime = "image/gif"
            case "public.heic":          mime = "image/heic"
            default:                     mime = fallbackMime
            }
        } else {
            mime = fallbackMime
        }
        return (width, height, mime)
    }

    // MARK: - 纯函数响应解析（可单测）

    /// 解析 OpenAI `/images/generations` 或 `/images/edits` 的同步 b64_json 响应（不含外链下载）。
    static func parseOpenAIResponseData(_ data: Data) throws -> [GeneratedImageOutput] {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = json["data"] as? [[String: Any]] else {
            throw NSError(domain: "ImageGen", code: -2, userInfo: [NSLocalizedDescriptionKey: "图像生成返回格式异常"])
        }
        var out: [GeneratedImageOutput] = []
        for item in arr {
            let revised = item["revised_prompt"] as? String
            if let b64 = item["b64_json"] as? String, let raw = Data(base64Encoded: b64), !raw.isEmpty {
                let meta = inspectImageMetadata(raw)
                out.append(GeneratedImageOutput(
                    data: raw,
                    mimeType: meta.mimeType,
                    pixelWidth: meta.width,
                    pixelHeight: meta.height,
                    revisedPrompt: revised
                ))
            }
        }
        guard !out.isEmpty else {
            throw NSError(domain: "ImageGen", code: -3, userInfo: [NSLocalizedDescriptionKey: "未返回图片"])
        }
        return out
    }

    /// 解析 Google Gemini `generateContent` 响应中的 `inlineData`/`inline_data` 图片与附带文本说明。
    static func parseGeminiResponseData(_ data: Data) throws -> [GeneratedImageOutput] {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "ImageGen", code: -2, userInfo: [NSLocalizedDescriptionKey: "Gemini 返回 JSON 异常"])
        }
        if let err = json["error"] as? [String: Any] {
            let msg = (err["message"] as? String) ?? "Gemini 生图返回错误"
            throw NSError(domain: "ImageGen", code: (err["code"] as? Int) ?? -4,
                          userInfo: [NSLocalizedDescriptionKey: msg])
        }
        guard let candidates = json["candidates"] as? [[String: Any]] else {
            throw NSError(domain: "ImageGen", code: -2, userInfo: [NSLocalizedDescriptionKey: "Gemini 未返回候选结果"])
        }

        var texts: [String] = []
        var rawImages: [(Data, String)] = []
        for cand in candidates {
            guard let content = cand["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]] else { continue }
            for part in parts {
                if let text = part["text"] as? String {
                    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty { texts.append(t) }
                }
                let inline = (part["inlineData"] as? [String: Any]) ?? (part["inline_data"] as? [String: Any])
                if let inline,
                   let b64 = inline["data"] as? String,
                   let raw = Data(base64Encoded: b64), !raw.isEmpty {
                    let mime = (inline["mimeType"] as? String)
                        ?? (inline["mime_type"] as? String)
                        ?? "image/png"
                    rawImages.append((raw, mime))
                }
            }
        }

        let caption = texts.isEmpty ? nil : texts.joined(separator: "\n")
        guard !rawImages.isEmpty else {
            let hint = caption.map { "未返回图片（模型回复：\($0.prefix(160))）" } ?? "Gemini 未返回图片"
            throw NSError(domain: "ImageGen", code: -3, userInfo: [NSLocalizedDescriptionKey: hint])
        }

        return rawImages.map { raw, declaredMime in
            let meta = inspectImageMetadata(raw, fallbackMime: declaredMime)
            return GeneratedImageOutput(
                data: raw,
                mimeType: meta.mimeType,
                pixelWidth: meta.width,
                pixelHeight: meta.height,
                captionText: caption
            )
        }
    }

    // MARK: - 网络执行

    private static func performOpenAIRequest(_ req: URLRequest) async throws -> [GeneratedImageOutput] {
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let msg = String(data: data, encoding: .utf8) ?? ""
            throw NSError(domain: "ImageGen", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "图像生成失败(HTTP \(http.statusCode)):\(msg.prefix(300))"])
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = json["data"] as? [[String: Any]] else {
            throw NSError(domain: "ImageGen", code: -2, userInfo: [NSLocalizedDescriptionKey: "图像生成返回格式异常"])
        }
        var out: [GeneratedImageOutput] = []
        for item in arr {
            let revised = item["revised_prompt"] as? String
            if let b64 = item["b64_json"] as? String, let raw = Data(base64Encoded: b64), !raw.isEmpty {
                let meta = inspectImageMetadata(raw)
                out.append(GeneratedImageOutput(
                    data: raw,
                    mimeType: meta.mimeType,
                    pixelWidth: meta.width,
                    pixelHeight: meta.height,
                    revisedPrompt: revised
                ))
            } else if let urlStr = item["url"] as? String,
                      let u = URL(string: urlStr),
                      let (raw, _) = try? await URLSession.shared.data(from: u),
                      !raw.isEmpty {
                let meta = inspectImageMetadata(raw)
                out.append(GeneratedImageOutput(
                    data: raw,
                    mimeType: meta.mimeType,
                    pixelWidth: meta.width,
                    pixelHeight: meta.height,
                    revisedPrompt: revised
                ))
            }
        }
        guard !out.isEmpty else {
            throw NSError(domain: "ImageGen", code: -3, userInfo: [NSLocalizedDescriptionKey: "未返回图片"])
        }
        return out
    }

    private static func performGeminiRequest(_ req: URLRequest) async throws -> [GeneratedImageOutput] {
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let msg = String(data: data, encoding: .utf8) ?? ""
            throw NSError(domain: "ImageGen", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "Gemini 生图失败(HTTP \(http.statusCode)):\(msg.prefix(300))"])
        }
        return try parseGeminiResponseData(data)
    }

    private static func normalizedBaseURL(_ raw: String) -> String {
        var base = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        return base
    }
}
